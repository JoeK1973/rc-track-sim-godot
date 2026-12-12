## The gaps between an indoor track and the hall's walls, and which of them
## have pit tables (lib/hallMargins.ts on the website is the same thing).
## Saved with a track as
##   hallMargins: {top: {gap: 1.0, pitTables: false}, right: ..., bottom: ..., left: ...}
## with gaps in metres, 0 for none. Tracks from before this existed have no
## hallMargins and keep the roomy hall they always had.
extends RefCounted

const SIDES := ["top", "right", "bottom", "left"]
const MAX_GAP := 20.0
## What the rostrum needs between the track and the wall. Its side of the hall
## is never tighter than this, whatever the gap says.
const ROSTRUM_ROOM := 1.65
## The least gap pit tables and their chairs fit in.
const TABLE_ROOM := 1.5
## A hall is never smaller than this, or the rostrum and its steps wouldn't fit.
const MIN_HALL := 3.0
## How far the walls stand back from where the gap ends: the gap is measured
## to the steel columns and doors, which stick out of the blockwork.
const WALL_DEPTH := 0.15
const OPPOSITE := {"top": "bottom", "bottom": "top", "left": "right", "right": "left"}


static func none() -> Dictionary:
	var out := {}
	for side in SIDES:
		out[side] = {"gap": 0.0, "pitTables": false}
	return out


## The hall of a track that doesn't say.
static func standard(rostrum: String) -> Dictionary:
	var out := {}
	for side in SIDES:
		out[side] = {"gap": 3.9 if side == rostrum else 3.2, "pitTables": side == OPPOSITE[rostrum]}
	return out


## A saved value tidied up, or null when there isn't one.
static func normalise(value):
	if not (value is Dictionary):
		return null
	var out := none()
	for side in SIDES:
		var v = value.get(side)
		if not (v is Dictionary):
			continue
		var gap = v.get("gap", 0.0)
		if (gap is float or gap is int) and is_finite(gap):
			out[side].gap = clampf(gap, 0.0, MAX_GAP)
		out[side].pitTables = v.get("pitTables") == true
	return out


## margins (or null) as they end up in the hall: room made for the rostrum,
## and no tables where they don't fit.
static func effective(margins, rostrum: String) -> Dictionary:
	var out: Dictionary = (margins if margins is Dictionary else standard(rostrum)).duplicate(true)
	out[rostrum].gap = maxf(out[rostrum].gap, ROSTRUM_ROOM)
	for side in SIDES:
		out[side].pitTables = out[side].pitTables and out[side].gap >= TABLE_ROOM - 0.001
	return out
