## The parts fitted to a car: one part per slot (see PartsCatalog). Produces the
## effective tuning from a base tuning, so upgrades are just data on top of
## the same simulation. Snapshotted with the car (to_dict / from_dict).
class_name VehicleLoadout
extends RefCounted

## slot -> part id
var slots := {}


func _init() -> void:
	for s in PartsCatalog.SLOTS:
		slots[s] = PartsCatalog.stock_part(s)


func has(id: String) -> bool:
	var s := PartsCatalog.slot_of(id)
	return s != "" and slots.get(s, "") == id


func part_in(slot: String) -> String:
	return slots.get(slot, PartsCatalog.stock_part(slot))


## Fit a part (replacing whatever is in its slot), or take it off (back to stock).
func set_fitted(id: String, on: bool) -> void:
	var s := PartsCatalog.slot_of(id)
	if s == "":
		return
	if on:
		slots[s] = id
	elif slots.get(s, "") == id:
		slots[s] = PartsCatalog.stock_part(s)


func fit(id: String) -> void:
	set_fitted(id, true)


## Extra weight over stock (kg).
func extra_mass() -> float:
	var kg := 0.0
	for s in slots:
		kg += float(PartsCatalog.PARTS.get(slots[s], {}).get("kg", 0))
	return kg


func apply(base: VehicleTuning) -> VehicleTuning:
	var t := base.duplicate() as VehicleTuning
	for s in PartsCatalog.SLOTS:
		PartsCatalog.apply_part(t, slots[s])
	var kg := extra_mass()
	if kg > 0.0:
		t.mass = base.mass + kg
		# accelerations are mass-independent in the sim; weight costs a little pull
		t.acceleration *= sqrt(base.mass / t.mass)
	return t


func to_dict() -> Dictionary:
	var d := {}
	for s in slots:
		if not PartsCatalog.is_stock(slots[s]):
			d[s] = slots[s]
	return d


func from_dict(d: Dictionary) -> void:
	_init()
	for k in d:
		var v = d[k]
		if typeof(v) == TYPE_BOOL:
			# old format: {part_id: fitted}
			if v:
				set_fitted(k, true)
		elif typeof(v) == TYPE_STRING and PartsCatalog.slot_of(v) == k:
			slots[k] = v
