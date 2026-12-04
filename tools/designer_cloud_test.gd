## Saves a throwaway track to your website account through the designer, the
## way the website does: create, update, make public, comment (add, edit,
## delete), copy, then deletes everything it made. Needs a signed-in account
## with at least one track set.
##   godot --path . -s res://tools/designer_cloud_test.gd
extends SceneTree

var failures := 0
var made: Array = [] # trackDesigns ids to delete at the end


func _init() -> void:
	_run.call_deferred()


func check(what: String, ok: bool, detail = "") -> void:
	print(("ok    " if ok else "FAIL  ") + what + ("" if ok else "   " + str(detail)))
	if not ok:
		failures += 1


func _frames(n := 3) -> void:
	for i in n:
		await process_frame


func _until(cond: Callable, seconds := 15.0) -> bool:
	var end := Time.get_ticks_msec() + int(seconds * 1000)
	while Time.get_ticks_msec() < end:
		if cond.call():
			return true
		await process_frame
	return cond.call()


func _run() -> void:
	var main = load("res://main.tscn").instantiate()
	root.add_child(main)
	await _frames(20)
	var client = main.client
	if not await _until(func() -> bool: return client.is_signed_in(), 10.0):
		print("Not signed in: sign in from the game first.")
		quit(2)
		return
	main._open_designer()
	var d = main.designer
	await _until(func() -> bool: return d.profile != null and d.track_sets.size() > 1, 20.0)
	print("role: %s, clubs: %d, username set: %s" % [d._role(), d.clubs.size(), d._username() != ""])
	var set_id := ""
	for s in d.track_sets:
		if s.id != "built-in":
			set_id = s.id
			break
	check("an account track set", set_id != "")
	d.new_design()
	d._pick_default_set(set_id)
	d.model.track_set_id = set_id
	d.model.name = "Godot designer test (delete me)"
	d._name.text = d.model.name
	d.model.add_piece({"type": "straight", "length": 2.0}, Vector2(50, 50))
	# Create.
	await d.save_design()
	var id: String = d.model.website_id
	if id != "":
		made.append(id)
	check("created on the website", id != "" and d._message.text == "Track design saved successfully.", d._message.text)
	var doc: Dictionary = await client.firestore_get("trackDesigns/" + id)
	check("stored like the website", doc.data is Dictionary and doc.data.ownerId == client.uid and doc.data.visibility == "private"
		and doc.data.placedPieces.size() == 1 and doc.data.get("officialClubTrack") == false and str(doc.data.get("createdAt", "")) != "", doc)
	# Update.
	d.model.add_piece({"type": "straight", "length": 2.0}, Vector2(30, 30))
	d.visibility = "public"
	await d.save_design()
	check("update saved", d._message.text == "Track changes saved successfully.", d._message.text)
	doc = await client.firestore_get("trackDesigns/" + id)
	check("update stored, now public", doc.data is Dictionary and doc.data.placedPieces.size() == 2 and doc.data.visibility == "public", doc)
	# Comments.
	d._refresh_all()
	check("comments button shows for a public track", d._comments_button.visible)
	await d._show_comments()
	check("no comments yet", d._comments.is_empty() and d._comment_status.text == "", d._comment_status.text)
	d._comment_text.text = "Test comment from the Godot designer"
	await d._post_comment()
	check("comment posted", d._comments.size() == 1 and d._comment_status.text == "", d._comment_status.text)
	await d._load_comments()
	check("comment listed from the website", d._comments.size() == 1 and str(d._comments[0].get("createdAt", "")) != "", d._comments)
	if not d._comments.is_empty():
		var c: Dictionary = d._comments[0]
		await d._save_comment(c, "Edited test comment")
		await d._load_comments()
		check("comment edited", d._comments.size() == 1 and d._comments[0].text == "Edited test comment", d._comments)
		d._delete_comment(d._comments[0])
		await _frames()
		var ask: ConfirmationDialog = null
		for ch in d.get_children():
			if ch is ConfirmationDialog and ch.dialog_text == "Delete this comment?":
				ask = ch
		ask.confirmed.emit()
		await _until(func() -> bool: return not d.busy, 10.0)
		await d._load_comments()
		check("comment deleted", d._comments.is_empty(), d._comments)
	d._comments_dialog.hide()
	# Copy (as if it were someone else's public track).
	d.load_design(doc.data, "", id, "Somebody", false)
	await d.make_copy()
	var copy: String = d.model.website_id
	if copy != id and copy != "":
		made.append(copy)
	check("copied to a private track", copy != id and copy != "" and not d.read_only and d.visibility == "private", d._message.text)
	var copied: Dictionary = await client.firestore_get("trackDesigns/" + copy)
	check("copy stored", copied.data is Dictionary and copied.data.name == "Godot designer test (delete me) (Copy)" and copied.data.visibility == "private", copied)
	# Clean up.
	for t in made:
		var code: int = await client.firestore_delete("trackDesigns/" + t)
		check("deleted test track " + t, code == 200, code)
	print("%d failure%s" % [failures, "" if failures == 1 else "s"])
	quit(1 if failures > 0 else 0)
