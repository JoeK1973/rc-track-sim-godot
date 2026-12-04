## The rules of a race event (heats, qualifying, finals), on a plain
## dictionary the host sends to everyone in the room and saves to Firestore
## (raceEvents). The website has the same rules in lib/online/raceEvent.ts:
## change both together (tools/race_event_test.gd writes test cases that the
## website's test checks too).
##
## An event:
##   {config, entries: [{id, name}], stage, heats: [[ids]], races: [race],
##    finals: [{letter, drivers: [ids]}], current: index of the next race}
## A race:
##   {kind: "seed"|"qual"|"final", round, heat, letter, leg, minutes,
##    drivers: [ids], results: null | [{id, laps, time}]}
## A result is laps completed and the race time (s) of the crossing that
## finished them; a driver who didn't run has no result.
## Stages: setup -> (seeding) -> qualifying -> break -> finals -> done.
extends RefCounted

const LETTERS := "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
const MAX_HEAT := 6

const DEFAULT_CONFIG := {
	"rounds": 3, # qualifying rounds
	"heatMinutes": 5,
	"ranking": "split", # "split": best single result; "rounds": points per round
	"countBest": 2, # rounds that count (round by round)
	"seeding": false, # a seeding run in random heats sets the qualifying heats
	"seedMinutes": 2,
	"finalSize": 6,
	"finalMinutes": 5,
	"bumpUps": false,
	"bumpCount": 2,
	"aLegs": 1,
	"aCountBest": 1,
	"breakOn": false, # a timed comfort break before the finals
	"breakMinutes": 10,
}


static func new_event(entries: Array, config: Dictionary = {}) -> Dictionary:
	var ev := {"config": clean_config(config), "entries": [], "stage": "setup", "heats": [], "races": [], "finals": [], "current": 0}
	for e in entries:
		ev.entries.append({"id": str(e.id), "name": str(e.get("name", "Driver"))})
	allocate(ev, ev.entries.map(func(e) -> String: return e.id))
	return ev


## Config with every value in range (missing values take the defaults).
static func clean_config(c: Dictionary) -> Dictionary:
	var out := DEFAULT_CONFIG.duplicate()
	for k in out:
		if c.has(k) and typeof(c[k]) in [TYPE_INT, TYPE_FLOAT, TYPE_BOOL, TYPE_STRING]:
			out[k] = c[k]
	out.rounds = clampi(int(out.rounds), 1, 10)
	out.heatMinutes = clampi(int(out.heatMinutes), 1, 30)
	out.ranking = "rounds" if out.ranking == "rounds" else "split"
	out.countBest = clampi(int(out.countBest), 1, out.rounds)
	out.seeding = out.seeding == true
	out.seedMinutes = clampi(int(out.seedMinutes), 1, 10)
	out.finalSize = clampi(int(out.finalSize), 2, MAX_HEAT)
	out.finalMinutes = clampi(int(out.finalMinutes), 1, 30)
	out.bumpUps = out.bumpUps == true
	out.bumpCount = clampi(int(out.bumpCount), 1, out.finalSize - 1)
	out.aLegs = clampi(int(out.aLegs), 1, 5)
	out.aCountBest = clampi(int(out.aCountBest), 1, out.aLegs)
	out.breakOn = out.breakOn == true
	out.breakMinutes = clampi(int(out.breakMinutes), 1, 60)
	return out


static func entry_name(ev: Dictionary, id: String) -> String:
	for e in ev.entries:
		if e.id == id:
			return e.name
	return "Driver"


## Heats for drivers in order fastest first: as even as possible, at most 6
## each, the fastest drivers in the last heat.
static func heats_from_order(order: Array) -> Array:
	var n := order.size()
	if n == 0:
		return []
	var count := ceili(n / float(MAX_HEAT))
	var heats: Array = []
	var at := 0
	for h in count:
		var size := n / count + (1 if h < n % count else 0)
		heats.append(order.slice(at, at + size))
		at += size
	heats.reverse()
	return heats


## Sets the qualifying heats from an order (setup only).
static func allocate(ev: Dictionary, order: Array) -> void:
	ev.heats = heats_from_order(order)


static func allocate_random(ev: Dictionary, rng: RandomNumberGenerator) -> void:
	var ids: Array = ev.entries.map(func(e) -> String: return e.id)
	_shuffle(ids, rng)
	allocate(ev, ids)


static func _shuffle(a: Array, rng: RandomNumberGenerator) -> void:
	for i in range(a.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var t = a[i]
		a[i] = a[j]
		a[j] = t


## Moves a driver to another heat (setup, or before the first qualifying
## result after seeding). Heat == heats.size() makes a new heat. False if full.
static func move_driver(ev: Dictionary, id: String, heat: int) -> bool:
	if not can_edit_heats(ev) or heat < 0 or heat > ev.heats.size():
		return false
	if heat < ev.heats.size() and ev.heats[heat].size() >= MAX_HEAT:
		return false
	for h in ev.heats:
		h.erase(id)
	if heat == ev.heats.size():
		ev.heats.append([])
	ev.heats[heat].append(id)
	ev.heats = ev.heats.filter(func(h) -> bool: return not h.is_empty())
	_rebuild_qualifying(ev)
	return true


static func can_edit_heats(ev: Dictionary) -> bool:
	if ev.stage == "setup":
		return true
	return ev.stage == "qualifying" and not ev.races.any(func(r) -> bool: return r.kind == "qual" and r.results != null)


## Drops a driver who left: out of the heats and any race not yet run.
static func remove_driver(ev: Dictionary, id: String) -> void:
	ev.entries = ev.entries.filter(func(e) -> bool: return e.id != id)
	for h in ev.heats:
		h.erase(id)
	ev.heats = ev.heats.filter(func(h) -> bool: return not h.is_empty())
	for i in range(ev.current, ev.races.size()):
		ev.races[i].drivers.erase(id)
	for f in ev.finals:
		if ev.stage != "finals" or not _final_started(ev, f.letter):
			f.drivers.erase(id)


static func _final_started(ev: Dictionary, letter: String) -> bool:
	return ev.races.any(func(r) -> bool: return r.kind == "final" and r.letter == letter and r.results != null)


## Starts the event: the seeding run or the first qualifying round.
static func start(ev: Dictionary, rng: RandomNumberGenerator) -> void:
	if ev.stage != "setup" or ev.entries.size() < 1:
		return
	ev.races = []
	ev.current = 0
	if ev.config.seeding:
		var ids: Array = ev.entries.map(func(e) -> String: return e.id)
		_shuffle(ids, rng)
		var h := 1
		for heat in heats_from_order(ids):
			ev.races.append(_race("seed", 1, h, "", 1, ev.config.seedMinutes, heat))
			h += 1
		ev.stage = "seeding"
	else:
		ev.stage = "qualifying"
		_rebuild_qualifying(ev)


static func _race(kind: String, round: int, heat: int, letter: String, leg: int, minutes: int, drivers: Array) -> Dictionary:
	return {"kind": kind, "round": round, "heat": heat, "letter": letter, "leg": leg, "minutes": minutes,
		"drivers": drivers.duplicate(), "results": null}


## The qualifying races from the heats: every round, heat by heat.
static func _rebuild_qualifying(ev: Dictionary) -> void:
	if ev.stage != "qualifying":
		return
	ev.races = ev.races.filter(func(r) -> bool: return r.kind != "qual")
	for round in range(1, ev.config.rounds + 1):
		var h := 1
		for heat in ev.heats:
			ev.races.append(_race("qual", round, h, "", 1, ev.config.heatMinutes, heat))
			h += 1


static func next_race(ev: Dictionary):
	return ev.races[ev.current] if ev.current < ev.races.size() else null


static func race_title(race: Dictionary) -> String:
	match race.kind:
		"seed":
			return "Seeding · Heat %d" % race.heat
		"qual":
			return "Qualifying round %d · Heat %d" % [race.round, race.heat]
	var title: String = "%s Final" % race.letter
	return title + (" · Leg %d" % race.leg if race.get("legs", 1) > 1 else "")


## Records the results of the current race and moves the event on.
static func record(ev: Dictionary, results: Array) -> void:
	var race = next_race(ev)
	if race == null:
		return
	race.results = []
	for r in results:
		if race.drivers.has(str(r.id)):
			race.results.append({"id": str(r.id), "laps": int(r.laps), "time": float(r.time)})
	race.results.sort_custom(_better)
	ev.current += 1
	if ev.current < ev.races.size():
		return
	match ev.stage:
		"seeding":
			ev.heats = heats_from_order(seeding_order(ev))
			ev.stage = "qualifying"
			_rebuild_qualifying(ev)
		"qualifying":
			_make_finals(ev)
			ev.stage = "break"
		"finals":
			_next_final(ev, race)


## a before b: more laps, then the earlier time (exact ties: by driver id,
## so the game and the website always agree).
static func _better(a: Dictionary, b: Dictionary) -> bool:
	if int(a.laps) != int(b.laps):
		return int(a.laps) > int(b.laps)
	if float(a.time) != float(b.time):
		return float(a.time) < float(b.time)
	return str(a.get("id", "")) < str(b.get("id", ""))


## A result for comparing: none counts as no laps.
static func _or_none(r) -> Dictionary:
	return r if r is Dictionary else {"laps": 0, "time": INF}


static func _result_in(race: Dictionary, id: String):
	if race.results == null:
		return null
	for r in race.results:
		if r.id == id:
			return r
	return null


## Finishing position (1 = won) in a race, or 0 if the driver had no result.
static func _position(race: Dictionary, id: String) -> int:
	if race.results == null:
		return 0
	for i in race.results.size():
		if race.results[i].id == id:
			return i + 1
	return 0


static func seeding_order(ev: Dictionary) -> Array:
	var rows: Array = ev.entries.map(func(e) -> Dictionary:
		var best = null
		for race in ev.races:
			if race.kind == "seed":
				var r = _result_in(race, e.id)
				if r != null:
					best = r
		var row: Dictionary = _or_none(best).duplicate()
		row["id"] = e.id
		return row)
	rows.sort_custom(_better)
	return rows.map(func(r) -> String: return r.id)


## The qualifying table, best first:
## [{id, name, results: [result or null per round], best, points (round by round), counted}]
static func qualifying_table(ev: Dictionary) -> Array:
	var cfg: Dictionary = ev.config
	var rounds: int = cfg.rounds
	var n: int = ev.entries.size()
	var rows: Array = []
	for e in ev.entries:
		var row := {"id": e.id, "name": e.name, "results": [], "positions": [], "best": null, "points": 0, "counted": []}
		for round in range(1, rounds + 1):
			row.results.append(null)
			row.positions.append(0)
		rows.append(row)
	for round in range(1, rounds + 1):
		# Everyone who ran this round, across its heats, ranked together.
		var all: Array = []
		for race in ev.races:
			if race.kind == "qual" and race.round == round and race.results != null:
				all.append_array(race.results)
		all.sort_custom(_better)
		for i in all.size():
			for row in rows:
				if row.id == all[i].id:
					row.results[round - 1] = all[i]
					row.positions[round - 1] = i + 1
	for row in rows:
		for r in row.results:
			if r != null and (row.best == null or _better(r, row.best)):
				row.best = r
		var pts: Array = row.positions.map(func(p: int) -> int: return p if p > 0 else n + 1)
		var order: Array = range(rounds)
		order.sort_custom(func(a, b) -> bool: return pts[a] < pts[b] or (pts[a] == pts[b] and a < b))
		row.counted = order.slice(0, cfg.countBest)
		row.points = 0
		for i in row.counted:
			row.points += pts[i]
	if cfg.ranking == "rounds":
		rows.sort_custom(func(a, b) -> bool:
			if a.points != b.points:
				return a.points < b.points
			var x := _or_none(a.best)
			var y := _or_none(b.best)
			if _better(x, y) != _better(y, x):
				return _better(x, y)
			return a.id < b.id)
	else:
		rows.sort_custom(func(a, b) -> bool: return _compare_split(a, b))
	return rows


## Split: best result, then the next best, and so on.
static func _compare_split(a: Dictionary, b: Dictionary) -> bool:
	var ra: Array = a.results.filter(func(r) -> bool: return r != null)
	var rb: Array = b.results.filter(func(r) -> bool: return r != null)
	ra.sort_custom(_better)
	rb.sort_custom(_better)
	for i in maxi(ra.size(), rb.size()):
		var x := _or_none(ra[i] if i < ra.size() else null)
		var y := _or_none(rb[i] if i < rb.size() else null)
		if _better(x, y):
			return true
		if _better(y, x):
			return false
	return a.id < b.id


## Finals from the qualifying order: A first. With bump-ups, every final but
## the lowest keeps places for drivers bumped up from the one below.
static func _make_finals(ev: Dictionary) -> void:
	var order: Array = qualifying_table(ev).map(func(r) -> String: return r.id)
	ev.finals = final_split(order, ev.config)


static func final_split(order: Array, cfg: Dictionary) -> Array:
	var n := order.size()
	var size: int = cfg.finalSize
	var direct: int = size - (cfg.bumpCount if cfg.bumpUps else 0)
	var count := 1 if n <= size else 1 + ceili((n - size) / float(direct))
	count = mini(count, LETTERS.length())
	var finals: Array = []
	var at := 0
	for i in count:
		var take := direct if i < count - 1 else n - at
		finals.append({"letter": LETTERS[i], "drivers": order.slice(at, at + take)})
		at += take
	return finals


## The comfort break is over: the lowest final goes first.
static func start_finals(ev: Dictionary) -> void:
	if ev.stage != "break" or ev.finals.is_empty():
		return
	ev.stage = "finals"
	_add_final(ev, ev.finals.size() - 1, 1)


static func _add_final(ev: Dictionary, index: int, leg: int) -> void:
	var f: Dictionary = ev.finals[index]
	var legs: int = ev.config.aLegs if index == 0 else 1
	var race := _race("final", 0, 0, f.letter, leg, ev.config.finalMinutes, f.drivers)
	race["legs"] = legs
	ev.races.append(race)


static func _next_final(ev: Dictionary, done: Dictionary) -> void:
	var index := LETTERS.find(done.letter)
	if index == 0:
		if done.leg < ev.config.aLegs:
			_add_final(ev, 0, done.leg + 1)
		else:
			ev.stage = "done"
		return
	if ev.config.bumpUps:
		for r in done.results.slice(0, ev.config.bumpCount):
			ev.finals[index - 1].drivers.append(r.id)
	_add_final(ev, index - 1, 1)


## A final's table, best first: [{id, name, results: [per leg], points, counted, best}].
## One leg: the race result. More: position points per leg, the best
## aCountBest legs count, ties broken by the best single leg.
static func final_table(ev: Dictionary, letter: String) -> Array:
	var legs: Array = ev.races.filter(func(r) -> bool: return r.kind == "final" and r.letter == letter)
	var drivers: Array = []
	for f in ev.finals:
		if f.letter == letter:
			drivers = f.drivers
	var rows: Array = []
	var n := drivers.size()
	var count: int = ev.config.aCountBest if letter == "A" else 1
	for id in drivers:
		var row := {"id": id, "name": entry_name(ev, id), "results": [], "positions": [], "points": 0, "counted": [], "best": null}
		for race in legs:
			var r = _result_in(race, id)
			row.results.append(r)
			var p := _position(race, id)
			row.positions.append(p)
			if r != null and (row.best == null or _better(r, row.best)):
				row.best = r
		var run: Array = range(legs.size()).filter(func(i) -> bool: return legs[i].results != null)
		var pts := {}
		for i in run:
			pts[i] = row.positions[i] if row.positions[i] > 0 else n + 1
		run.sort_custom(func(a, b) -> bool: return pts[a] < pts[b] or (pts[a] == pts[b] and a < b))
		row.counted = run.slice(0, count)
		for i in row.counted:
			row.points += pts[i]
		row["bestPosition"] = row.positions.filter(func(p: int) -> bool: return p > 0).min() if row.positions.any(func(p: int) -> bool: return p > 0) else n + 1
		rows.append(row)
	rows.sort_custom(func(a, b) -> bool:
		if a.points != b.points:
			return a.points < b.points
		if a.bestPosition != b.bestPosition:
			return a.bestPosition < b.bestPosition
		var x := _or_none(a.best)
		var y := _or_none(b.best)
		if _better(x, y) != _better(y, x):
			return _better(x, y)
		return a.id < b.id)
	return rows


## Everyone's overall position: the A final, then the B final (less anyone
## bumped up), and so on. [{id, name, position, letter}]
static func overall(ev: Dictionary) -> Array:
	var out: Array = []
	var placed := {}
	for f in ev.finals:
		for row in final_table(ev, f.letter):
			if placed.has(row.id):
				continue
			placed[row.id] = true
			out.append({"id": row.id, "name": row.name, "position": out.size() + 1, "letter": f.letter})
	return out


## "18 laps in 5:03.45"
static func format_result(r) -> String:
	if not (r is Dictionary):
		return "—"
	var t := float(r.time)
	var m := int(t / 60.0)
	return "%d lap%s in %d:%05.2f" % [int(r.laps), "" if int(r.laps) == 1 else "s", m, t - m * 60.0]
