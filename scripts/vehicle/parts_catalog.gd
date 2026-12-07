## Every part Orsetto can carry, grouped in slots. One part per slot; the
## first part of each slot is the stock one. A part is pure data: a list of
## changes to the tuning, so adding a part never touches the simulation.
##
## Modifier ops: "add", "mul", "set" on a VehicleTuning property. `kg` is the
## part's weight over stock: heavier cars accelerate a little slower.
class_name PartsCatalog
extends RefCounted

const SLOTS := ["tyres", "suspension", "drivetrain", "gearbox", "intake", "lights", "roof", "front", "under", "boot", "strange"]

const SLOT_NAMES := {
	"tyres": "Tyres", "suspension": "Suspension", "drivetrain": "Drivetrain", "gearbox": "Gearbox",
	"intake": "Air intake", "lights": "Lights", "roof": "Roof", "front": "Front", "under": "Underbody",
	"boot": "Boot", "strange": "Strange",
}

const PARTS := {
	# --- tyres ---
	"stock_tyres": {"slot": "tyres", "name": "Stock tyres", "desc": "Narrow 145s. Fine on asphalt, nervous on gravel.", "kg": 0, "mods": []},
	"road_tyres": {"slot": "tyres", "name": "Sport road tyres", "desc": "Soft compound. Sticks to asphalt, slides around everywhere else.",
		"kg": 0, "mods": [["onroad_grip_mult", "set", 1.12], ["offroad_drag_mult", "set", 1.15], ["offroad_grip_blend", "set", -0.08], ["max_speed", "add", 1.5]]},
	"all_terrain": {"slot": "tyres", "name": "All-terrain tyres", "desc": "More grip and less drag off the asphalt. Slightly less grip on it.",
		"kg": 12, "mods": [["wheel_radius", "add", 0.035], ["offroad_grip_blend", "set", 0.5], ["offroad_drag_mult", "set", 0.55], ["onroad_grip_mult", "set", 0.93]]},
	"mud_tyres": {"slot": "tyres", "name": "Mud-terrain tyres", "desc": "Big knobbly tread. Bites in mud, grass and wet gravel; hums and wanders on the road.",
		"kg": 20, "mods": [["wheel_radius", "add", 0.06], ["offroad_grip_blend", "set", 0.85], ["offroad_drag_mult", "set", 0.35], ["onroad_grip_mult", "set", 0.84], ["offroad_accel_blend", "set", 0.3], ["max_speed", "add", -1.5]]},
	# --- suspension ---
	"stock_suspension": {"slot": "suspension", "name": "Stock springs", "desc": "Low and soft-ish. Scrapes on rough tracks.", "kg": 0, "mods": []},
	"lift_kit": {"slot": "suspension", "name": "Lift kit", "desc": "Taller, softer suspension. Clears rocks and lands softly.",
		"kg": 8, "mods": [["suspension_rest_length", "add", 0.13], ["suspension_frequency", "add", -0.15], ["landing_damage_mult", "mul", 0.4], ["rough_damage_mult", "mul", 0.4], ["rough_drag_mult", "mul", 0.85], ["center_of_mass_offset:y", "add", 0.05]]},
	"long_travel": {"slot": "suspension", "name": "Long-travel suspension", "desc": "Rally dampers with a lot of travel. Floats over bumps and big landings, leans in corners.",
		"kg": 15, "mods": [["suspension_rest_length", "add", 0.22], ["suspension_frequency", "add", -0.35], ["suspension_damping", "add", 0.12], ["max_suspension_force_mult", "add", 1.5], ["rough_drag_mult", "mul", 0.6], ["landing_damage_mult", "mul", 0.2], ["air_self_right", "add", 2.0], ["max_yaw_rate", "mul", 0.94], ["center_of_mass_offset:y", "add", 0.09]]},
	# --- drivetrain ---
	"fwd": {"slot": "drivetrain", "name": "Front-wheel drive", "desc": "The front wheels pull. Light and simple.", "kg": 0, "mods": []},
	"four_by_four": {"slot": "drivetrain", "name": "4×4 conversion", "desc": "A transfer box and a rear diff from a scrapped van. Pulls through mud, sand and up loose slopes.",
		"kg": 60, "mods": [["offroad_accel_blend", "set", 0.75], ["slope_assist", "set", 0.6], ["fuel_throttle_rate", "mul", 1.12], ["drift_lateral_grip", "add", 0.5]]},
	# --- gearbox ---
	"stock_gearbox": {"slot": "gearbox", "name": "5-speed gearbox", "desc": "The original. Does everything a bit.", "kg": 0, "mods": []},
	"low_range": {"slot": "gearbox", "name": "Low-range gearbox", "desc": "Short gears: crawls up anything and jumps off the line, but runs out of revs at 95.",
		"kg": 10, "mods": [["acceleration", "mul", 1.6], ["max_speed", "mul", 0.64], ["accel_curve_exp", "mul", 1.6], ["slope_assist", "add", 0.4]]},
	"overdrive": {"slot": "gearbox", "name": "Overdrive 6th gear", "desc": "A long top gear for the plain. More top speed, less fuel, lazier pull.",
		"kg": 6, "mods": [["max_speed", "add", 5.0], ["acceleration", "mul", 0.9], ["fuel_throttle_rate", "mul", 0.82]]},
	# --- intake ---
	"stock_intake": {"slot": "intake", "name": "Stock air intake", "desc": "Behind the grille, low. Deep water chokes the engine.", "kg": 0, "mods": []},
	"snorkel": {"slot": "intake", "name": "Snorkel", "desc": "Raised air intake. Wade through deep river channels at a decent pace.",
		"kg": 4, "mods": [["flood_depth", "set", 1.35]]},
	# --- lights ---
	"stock_lights": {"slot": "lights", "name": "Stock headlights", "desc": "Two yellowish squares.", "kg": 0, "mods": []},
	"light_bar": {"slot": "lights", "name": "Roof light bar", "desc": "A long-range light on the roof for night driving.",
		"kg": 6, "mods": [["wind_exposure", "add", 0.04]]},
	"fog_lamps": {"slot": "lights", "name": "Fog lamps", "desc": "Two wide, low lamps in the bumper. They light the verge under the fog instead of the fog.",
		"kg": 3, "mods": []},
	# --- roof ---
	"no_roof": {"slot": "roof", "name": "Bare roof", "desc": "Nothing up there.", "kg": 0, "mods": []},
	"roof_rack": {"slot": "roof", "name": "Roof rack", "desc": "A steel basket. Looks the part, catches the wind.",
		"kg": 12, "mods": [["wind_exposure", "add", 0.12]]},
	"jerry_cans": {"slot": "roof", "name": "Rack with jerry cans", "desc": "Two 10-litre cans on the roof: twice the range between petrol stations.",
		"kg": 32, "mods": [["fuel_capacity", "add", 20.0], ["wind_exposure", "add", 0.15], ["center_of_mass_offset:y", "add", 0.04]]},
	# --- front ---
	"no_front": {"slot": "front", "name": "Bare bumper", "desc": "Plastic.", "kg": 0, "mods": []},
	"bull_bar": {"slot": "front", "name": "Bull bar", "desc": "A steel frame on the nose. Shoves maize and wheat aside instead of wading through it.",
		"kg": 25, "mods": [["crop_drag_mult", "set", 0.35], ["impact_damage_mult", "mul", 0.5]]},
	"forestry_bar": {"slot": "front", "name": "Forestry push bar", "desc": "A heavy frame off a logging tractor. Above about 15 km/h it throws trees down instead of stopping dead.",
		"kg": 45, "mods": [["tree_ram", "set", 1.0], ["crop_drag_mult", "set", 0.5], ["impact_damage_mult", "mul", 0.4]]},
	# --- underbody ---
	"no_under": {"slot": "under", "name": "Bare underbody", "desc": "Exhaust, sump and fuel tank, all within reach of the rocks.", "kg": 0, "mods": []},
	"skid_plates": {"slot": "under", "name": "Skid plates", "desc": "Steel sheets under the sump and tank. Slides over rocky ground instead of catching on it.",
		"kg": 18, "mods": [["rough_drag_mult", "mul", 0.55], ["rough_damage_mult", "mul", 0.3], ["water_drag", "mul", 0.9]]},
	# --- boot ---
	"empty_boot": {"slot": "boot", "name": "Empty boot", "desc": "Some old maps and a blanket.", "kg": 0, "mods": []},
	"ballast": {"slot": "boot", "name": "Ballast", "desc": "Sandbags in the boot. Heavier and slower, but the Bora can't push you around.",
		"kg": 90, "mods": [["wind_exposure", "mul", 0.45], ["center_of_mass_offset:y", "add", -0.06], ["air_self_right", "add", 1.0]]},
	# --- strange ---
	"no_strange": {"slot": "strange", "name": "Nothing strange", "desc": "Just a car.", "kg": 0, "mods": []},
	"floating_stone": {"slot": "strange", "name": "Floating stone", "desc": "A pale stone from under the floating rock, bolted to the floor. Hold FLY and the car rises; let go and it settles slowly.",
		"kg": 20, "mods": [["flight_power", "set", 1.0], ["air_self_right", "add", 3.0]]},
}

## Stats shown in the workshop, each 0..1 for a bar. Computed from a tuning,
## so the panel can compare the fitted car with a candidate part.
const STATS := ["Top speed", "Pull", "Grip on asphalt", "Grip off road", "Rough ground", "Wading", "Range", "Wind"]


static func stock_part(slot: String) -> String:
	for id in PARTS:
		if PARTS[id].slot == slot:
			return id
	return ""


static func parts_for(slot: String) -> Array[String]:
	var out: Array[String] = []
	for id in PARTS:
		if PARTS[id].slot == slot:
			out.append(id)
	return out


static func is_stock(id: String) -> bool:
	return PARTS.has(id) and stock_part(PARTS[id].slot) == id


static func slot_of(id: String) -> String:
	return PARTS[id].slot if PARTS.has(id) else ""


static func display_name(id: String) -> String:
	return PARTS[id].name if PARTS.has(id) else id


## Apply one part's modifiers to a tuning, in place.
static func apply_part(t: VehicleTuning, id: String) -> void:
	if not PARTS.has(id):
		return
	for m in PARTS[id].mods:
		var prop: String = m[0]
		var op: String = m[1]
		var val: float = m[2]
		var comp := ""
		if ":" in prop:
			comp = prop.get_slice(":", 1)
			prop = prop.get_slice(":", 0)
		var cur = t.get(prop)
		if comp != "":
			var vec: Vector3 = cur
			vec[comp] = _op(vec[comp], op, val)
			t.set(prop, vec)
		else:
			t.set(prop, _op(float(cur), op, val))


static func _op(cur: float, op: String, val: float) -> float:
	match op:
		"add": return cur + val
		"mul": return cur * val
		"set": return val
	return cur


static func stats(t: VehicleTuning, base: VehicleTuning) -> Dictionary:
	var off := clampf(0.45 + 0.55 * t.offroad_grip_blend, 0.0, 1.0)
	var rough := clampf(1.0 - 0.5 * t.rough_drag_mult + (t.suspension_rest_length - base.suspension_rest_length) * 1.2, 0.0, 1.0)
	return {
		"Top speed": clampf((t.max_speed - 25.0) / 25.0, 0.0, 1.0),
		"Pull": clampf(t.acceleration / 26.0 * (1.0 + 0.3 * t.slope_assist), 0.0, 1.0),
		"Grip on asphalt": clampf(t.onroad_grip_mult - 0.25, 0.0, 1.0),
		"Grip off road": clampf(off * (1.0 + 0.25 * t.offroad_accel_blend), 0.0, 1.0),
		"Rough ground": rough,
		"Wading": clampf(t.flood_depth / 1.5, 0.0, 1.0),
		"Range": clampf(base.fuel_throttle_rate / t.fuel_throttle_rate * t.fuel_capacity / 45.0, 0.0, 1.0),
		"Wind": clampf(1.0 - t.wind_exposure * 0.55, 0.0, 1.0),
	}
