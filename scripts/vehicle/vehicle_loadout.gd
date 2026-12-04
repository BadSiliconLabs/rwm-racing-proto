## The parts fitted to a car. Produces the effective tuning from a base tuning,
## so upgrades are just data on top of the same simulation.
class_name VehicleLoadout
extends RefCounted

const UPGRADES := {
	"all_terrain": {"name": "All-terrain tyres", "desc": "More grip and less drag off the asphalt. Slightly less grip on it."},
	"lift_kit": {"name": "Lift kit", "desc": "Taller, softer suspension. Clears rocks and survives hard landings."},
	"snorkel": {"name": "Snorkel", "desc": "Raised air intake. Wade through deep river channels without flooding the engine."},
	"light_bar": {"name": "Roof light bar", "desc": "A long-range light on the roof for night and fog."},
}

var fitted := {"all_terrain": false, "lift_kit": false, "snorkel": false, "light_bar": false}


func has(id: String) -> bool:
	return fitted.get(id, false)


func set_fitted(id: String, on: bool) -> void:
	fitted[id] = on


func apply(base: VehicleTuning) -> VehicleTuning:
	var t := base.duplicate() as VehicleTuning
	if has("all_terrain"):
		t.wheel_radius += 0.035
		t.offroad_grip_blend = 0.5
		t.offroad_drag_mult = 0.55
		t.onroad_grip_mult = 0.93
	if has("lift_kit"):
		t.suspension_rest_length += 0.13
		t.suspension_frequency -= 0.15
		t.landing_damage_mult *= 0.4
		t.rough_damage_mult *= 0.4
		t.center_of_mass_offset.y += 0.05
	if has("snorkel"):
		t.flood_depth = 1.35
	return t


func to_dict() -> Dictionary:
	return fitted.duplicate()


func from_dict(d: Dictionary) -> void:
	for k in fitted:
		fitted[k] = bool(d.get(k, false))
