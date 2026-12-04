## Full simulation snapshot of one vehicle. Everything needed to rewind /
## replay / reconcile a car lives here (rigid body state + controller state).
class_name VehicleState
extends RefCounted

var tick: int = 0
var transform := Transform3D.IDENTITY
var linear_velocity := Vector3.ZERO
var angular_velocity := Vector3.ZERO
var boost_amount: float = 0.0
var boost_timer: float = 0.0       # remaining time of an active timed boost (mini-turbo)
var drift_dir: int = 0             # -1, 0, 1
var drift_charge: float = 0.0
var upside_down_time: float = 0.0
var lights_on: bool = false
var condition: Dictionary = {}     # VehicleCondition.to_dict()
var loadout: Dictionary = {}       # VehicleLoadout.to_dict()


func to_dict() -> Dictionary:
	return {
		"t": tick, "x": transform, "lv": linear_velocity, "av": angular_velocity,
		"ba": boost_amount, "bt": boost_timer, "dd": drift_dir, "dc": drift_charge,
		"ud": upside_down_time, "lo": lights_on, "cd": condition, "ld": loadout,
	}


static func from_dict(d: Dictionary) -> VehicleState:
	var s := VehicleState.new()
	s.tick = d.get("t", 0)
	s.transform = d.get("x", Transform3D.IDENTITY)
	s.linear_velocity = d.get("lv", Vector3.ZERO)
	s.angular_velocity = d.get("av", Vector3.ZERO)
	s.boost_amount = d.get("ba", 0.0)
	s.boost_timer = d.get("bt", 0.0)
	s.drift_dir = d.get("dd", 0)
	s.drift_charge = d.get("dc", 0.0)
	s.upside_down_time = d.get("ud", 0.0)
	s.lights_on = d.get("lo", false)
	s.condition = d.get("cd", {})
	s.loadout = d.get("ld", {})
	return s
