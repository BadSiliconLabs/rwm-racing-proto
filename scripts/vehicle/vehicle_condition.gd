## Wear, damage, fuel and temperature of one car. Part of the simulation state
## (snapshotted with the car), never a game-over: at worst the car limps.
class_name VehicleCondition
extends RefCounted

const PARTS := ["tyres", "suspension", "radiator", "engine", "lights"]

var parts := {"tyres": 1.0, "suspension": 1.0, "radiator": 1.0, "engine": 1.0, "lights": 1.0}
var fuel: float = 20.0          ## litres
var engine_temp: float = 20.0   ## °C
var odometer: float = 0.0       ## km
var flooded: bool = false       ## engine took in water; clears after repair


func part(name: String) -> float:
	return parts.get(name, 1.0)


func damage(name: String, amount: float) -> void:
	if amount <= 0.0:
		return
	parts[name] = clampf(parts.get(name, 1.0) - amount, 0.0, 1.0)


func repair_all() -> void:
	for p in PARTS:
		parts[p] = 1.0
	flooded = false


func is_overheating() -> bool:
	return engine_temp > 112.0


func is_limp() -> bool:
	return fuel <= 0.0 or part("engine") < 0.15 or flooded


## Multiplier on engine acceleration.
func power_multiplier() -> float:
	var m := 0.45 + 0.55 * part("engine")
	if is_overheating():
		m *= 0.55
	return m


func tyre_grip() -> float:
	return 0.6 + 0.4 * part("tyres")


## Constant steering bias from a bent suspension (pulls left).
func steer_pull() -> float:
	return -(1.0 - part("suspension")) * 0.14


func worst_part() -> String:
	var worst := ""
	var v := 1.01
	for p in PARTS:
		if parts[p] < v:
			v = parts[p]
			worst = p
	return worst


func copy_from(o: VehicleCondition) -> void:
	parts = o.parts.duplicate()
	fuel = o.fuel
	engine_temp = o.engine_temp
	odometer = o.odometer
	flooded = o.flooded


func to_dict() -> Dictionary:
	return {"p": parts.duplicate(), "f": fuel, "t": engine_temp, "o": odometer, "w": flooded}


static func from_dict(d: Dictionary) -> VehicleCondition:
	var c := VehicleCondition.new()
	c.parts = (d.get("p", c.parts) as Dictionary).duplicate()
	c.fuel = d.get("f", c.fuel)
	c.engine_temp = d.get("t", c.engine_temp)
	c.odometer = d.get("o", 0.0)
	c.flooded = d.get("w", false)
	return c
