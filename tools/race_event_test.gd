## Checks the race event rules (scripts/online/race_event.gd), then writes the
## same cases with their answers for the website's port to check against.
##   godot --path . --headless -s res://tools/race_event_test.gd -- [cases.json]
extends SceneTree

const RaceEvent = preload("res://scripts/online/race_event.gd")

var failures := 0
var cases: Array = []


func _init() -> void:
	_run()
	quit(1 if failures > 0 else 0)


func check(what: String, ok: bool, detail = "") -> void:
	print(("ok    " if ok else "FAIL  ") + what + ("" if ok else "   " + str(detail)))
	if not ok:
		failures += 1


func _entries(n: int) -> Array:
	var out: Array = []
	for i in n:
		out.append({"id": "d%d" % (i + 1), "name": "Driver %d" % (i + 1)})
	return out


## Plays an event to the end. `result` gives each driver's result in a race.
func _play(ev: Dictionary, result: Callable, rng_seed: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = rng_seed
	var log: Array = []
	RaceEvent.start(ev, rng)
	var guard := 0
	while ev.stage != "done" and guard < 200:
		guard += 1
		if ev.stage == "break":
			RaceEvent.start_finals(ev)
			continue
		var race: Dictionary = RaceEvent.next_race(ev)
		var results: Array = race.drivers.map(func(id: String) -> Dictionary: return result.call(id, race))
		log.append({"drivers": race.drivers.duplicate(), "results": results})
		RaceEvent.record(ev, results)
	return log


func _ids(rows: Array) -> Array:
	return rows.map(func(r) -> String: return r.id)


## Driver dN is faster the higher N is, with a twist per race.
func _skill(id: String, race: Dictionary) -> Dictionary:
	var n := int(id.substr(1))
	var twist := (n * 7 + int(race.round) * 3 + int(race.leg) * 5) % 4
	return {"id": id, "laps": 10 + n / 3, "time": 300.0 + 10.0 - n + twist * 0.7}


func _run() -> void:
	# Heats: as even as possible, at most 6, fastest last.
	var h := RaceEvent.heats_from_order(["a", "b", "c", "d", "e", "f", "g"])
	check("7 drivers make heats of 3 and 4, fastest last", h == [["e", "f", "g"], ["a", "b", "c", "d"]], h)
	h = RaceEvent.heats_from_order(range(13).map(func(i) -> String: return str(i)))
	check("13 drivers make 3 heats", h.map(func(x) -> int: return x.size()) == [4, 4, 5], h)
	# Finals split.
	var f := RaceEvent.final_split(range(1, 15).map(func(i) -> String: return "q%d" % i),
		RaceEvent.clean_config({"bumpUps": true, "bumpCount": 2}))
	check("14 drivers, bump 2: A 4, B 4, C 6", f.map(func(x) -> int: return x.drivers.size()) == [4, 4, 6]
		and f[0].letter == "A" and f[2].letter == "C", f)
	f = RaceEvent.final_split(range(1, 9).map(func(i) -> String: return "q%d" % i), RaceEvent.clean_config({}))
	check("8 drivers, no bumps: A 6, B 2", f.map(func(x) -> int: return x.drivers.size()) == [6, 2], f)
	check("format", RaceEvent.format_result({"laps": 18, "time": 303.45}) == "18 laps in 5:03.45", RaceEvent.format_result({"laps": 18, "time": 303.45}))

	# Event 1: 8 drivers, split, bump-ups, A final 3 legs best 2.
	var cfg := {"rounds": 3, "ranking": "split", "bumpUps": true, "bumpCount": 2, "aLegs": 3, "aCountBest": 2}
	var ev := RaceEvent.new_event(_entries(8), cfg)
	check("8 drivers: 2 heats of 4", ev.heats.map(func(x) -> int: return x.size()) == [4, 4], ev.heats)
	var log := _play(ev, _skill, 1)
	check("6 qualifying races", ev.races.filter(func(r) -> bool: return r.kind == "qual").size() == 6)
	var q := RaceEvent.qualifying_table(ev)
	check("split: fastest first", _ids(q).slice(0, 3) == ["d8", "d7", "d6"], _ids(q))
	check("finals: A 4 + 2 bumped, B 4", ev.finals[0].drivers.size() == 6 and ev.finals[1].drivers.size() == 4, ev.finals)
	var b_final: Array = ev.races.filter(func(r) -> bool: return r.kind == "final" and r.letter == "B")
	check("B final runs first, once", ev.races.find(b_final[0]) < ev.races.find(ev.races.filter(func(r) -> bool: return r.letter == "A")[0]) and b_final.size() == 1)
	check("top 2 of B bumped into A", ev.finals[0].drivers.slice(4) == _ids(b_final[0].results).slice(0, 2), [ev.finals[0].drivers, b_final[0].results])
	check("A final has 3 legs", ev.races.filter(func(r) -> bool: return r.letter == "A").size() == 3)
	var a := RaceEvent.final_table(ev, "A")
	check("A final: best 2 legs count", a.all(func(r) -> bool: return r.counted.size() == 2))
	var all := RaceEvent.overall(ev)
	check("overall has everyone once", all.size() == 8 and _ids(all).duplicate() != [] and _unique(_ids(all)), _ids(all))
	check("bumped drivers placed in A", all.slice(0, 6).all(func(r) -> bool: return r.letter == "A"))
	cases.append({"name": "split, bump-ups, A legs", "entries": _entries(8), "config": cfg, "seed_order": null, "log": log,
		"expect": _expect(ev)})

	# Event 2: round by round, best 2 of 3; a driver who misses a round.
	cfg = {"rounds": 3, "ranking": "rounds", "countBest": 2}
	ev = RaceEvent.new_event(_entries(5), cfg)
	var miss := func(id: String, race: Dictionary) -> Dictionary:
		var r := _skill(id, race)
		if id == "d5" and race.kind == "qual" and race.round == 1:
			r.laps = 0
			r.time = 0.0
		return r
	log = _play(ev, miss, 2)
	q = RaceEvent.qualifying_table(ev)
	var d5: Dictionary = q.filter(func(r) -> bool: return r.id == "d5")[0]
	check("round by round: d5's bad round dropped", d5.points == 2 and q[0].id == "d5", q.map(func(r) -> String: return "%s:%d" % [r.id, r.points]))
	check("one final for 5", ev.finals.size() == 1 and ev.stage == "done")
	cases.append({"name": "round by round", "entries": _entries(5), "config": cfg, "log": log, "expect": _expect(ev)})

	# Event 3: seeding run sets the qualifying heats.
	cfg = {"rounds": 2, "seeding": true}
	ev = RaceEvent.new_event(_entries(9), cfg)
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	RaceEvent.start(ev, rng)
	check("seeding races first", ev.stage == "seeding" and ev.races.all(func(r) -> bool: return r.kind == "seed"))
	while ev.stage == "seeding":
		var race: Dictionary = RaceEvent.next_race(ev)
		RaceEvent.record(ev, race.drivers.map(func(id: String) -> Dictionary: return _skill(id, race)))
	check("qualifying heats from seeding: fastest last", ev.heats[-1].has("d9") and ev.heats[0].has("d1"), ev.heats)
	check("heats can still change before qualifying", RaceEvent.can_edit_heats(ev) and RaceEvent.move_driver(ev, "d1", 1))
	check("moving rebuilds qualifying", ev.races.filter(func(r) -> bool: return r.kind == "qual" and r.drivers.has("d1")).all(func(r) -> bool: return r.heat == 2))
	# Driver leaves mid-event.
	RaceEvent.remove_driver(ev, "d2")
	check("a driver who leaves is out of later races", not ev.races.slice(ev.current).any(func(r) -> bool: return r.drivers.has("d2")))

	if not OS.get_cmdline_user_args().is_empty():
		var file := FileAccess.open(OS.get_cmdline_user_args()[0], FileAccess.WRITE)
		file.store_string(JSON.stringify(cases, "\t"))
		print("cases written")
	print("%d failure%s" % [failures, "" if failures == 1 else "s"])


func _unique(a: Array) -> bool:
	var seen := {}
	for x in a:
		if seen.has(x):
			return false
		seen[x] = true
	return true


func _expect(ev: Dictionary) -> Dictionary:
	return {"qualifying": _ids(RaceEvent.qualifying_table(ev)),
		"finals": ev.finals.map(func(f) -> Dictionary: return {"letter": f.letter, "drivers": f.drivers}),
		"order": ev.races.map(func(r) -> String: return RaceEvent.race_title(r)),
		"overall": _ids(RaceEvent.overall(ev))}
