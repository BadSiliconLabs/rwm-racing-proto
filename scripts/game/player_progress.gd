## What the player has: parts owned (found, or given by the mechanic), the part
## caches already emptied, the car's loadout and where it was left. Saved to
## user:// as JSON. Saving is automatic: on finding a part, on leaving the
## workshop, every half minute, and when the app goes to the background.
class_name PlayerProgress
extends RefCounted

const PATH := "user://orsetto_save.json"
const VERSION := 1
## The mechanic has these lying around from the start.
const STARTER_PARTS := ["all_terrain", "roof_rack"]

var owned: Array[String] = []          ## part ids the player has (stock parts are always owned)
var found: Array[String] = []          ## cache ids already emptied
var loadout: Dictionary = {}           ## VehicleLoadout.to_dict()
var car_transform := Transform3D.IDENTITY
var has_car_transform := false
var fuel := -1.0
var time_of_day := -1.0
var distance_km := 0.0
var best_runs: Dictionary = {}
var discovered: Dictionary = {}       ## strange places seen (map marks)
var felled: Array = []                ## trees knocked down: [kx, kz] (SliceWorld.tree_key)
var centre: Array = []                ## map centre (lat, lon) the save was made on


func _init() -> void:
	reset()


func reset() -> void:
	owned.clear()
	for p in STARTER_PARTS:
		owned.append(p)
	found.clear()
	loadout = {}
	has_car_transform = false
	fuel = -1.0
	time_of_day = -1.0
	distance_km = 0.0
	best_runs = {}
	discovered = {}
	felled = []


func owns(id: String) -> bool:
	return PartsCatalog.is_stock(id) or id in owned


func add_part(id: String) -> bool:
	if owns(id):
		return false
	owned.append(id)
	return true


func mark_found(cache_id: String) -> void:
	if not cache_id in found:
		found.append(cache_id)


func is_found(cache_id: String) -> bool:
	return cache_id in found


## Parts found but not yet fitted, for the "in the boot" note.
func unfitted(lo: VehicleLoadout) -> Array[String]:
	var out: Array[String] = []
	for id in owned:
		if not lo.has(id):
			out.append(id)
	return out


func to_dict() -> Dictionary:
	var x := car_transform
	return {
		"v": VERSION, "owned": owned, "found": found, "loadout": loadout,
		"car": [x.origin.x, x.origin.y, x.origin.z, x.basis.get_euler().y] if has_car_transform else [],
		"fuel": fuel, "tod": time_of_day, "km": distance_km, "runs": best_runs, "seen": discovered, "felled": felled, "centre": centre,
	}


func from_dict(d: Dictionary) -> void:
	reset()
	owned.clear()
	for p in d.get("owned", STARTER_PARTS):
		if PartsCatalog.PARTS.has(p):
			owned.append(p)
	for c in d.get("found", []):
		found.append(str(c))
	loadout = d.get("loadout", {})
	var car: Array = d.get("car", [])
	if car.size() == 4:
		car_transform = Transform3D(Basis(Vector3.UP, float(car[3])), Vector3(car[0], car[1], car[2]))
		has_car_transform = true
	fuel = float(d.get("fuel", -1.0))
	time_of_day = float(d.get("tod", -1.0))
	distance_km = float(d.get("km", 0.0))
	best_runs = d.get("runs", {})
	discovered = d.get("seen", {})
	felled = d.get("felled", [])
	centre = d.get("centre", [46.11, 12.87])


func save() -> bool:
	var f := FileAccess.open(PATH, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(to_dict()))
	return true


## Returns false when there is no save (a fresh start).
func load_save() -> bool:
	if not FileAccess.file_exists(PATH):
		return false
	var d = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	if typeof(d) != TYPE_DICTIONARY:
		return false
	from_dict(d)
	return true


static func delete_save() -> void:
	if FileAccess.file_exists(PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(PATH))
