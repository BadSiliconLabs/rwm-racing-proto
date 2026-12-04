## Surface types baked into data/slice/surface.bin and how they drive.
##  grip  : multiplier on lateral grip and steering authority
##  drag  : rolling resistance (m/s² of deceleration)
##  accel : multiplier on engine acceleration (wheelspin / sinking)
##  rough : 0..1 how bumpy it feels (camera rumble, tyre wear, sound)
##  offroad: whether all-terrain tyres help here
class_name Surfaces
extends RefCounted

const GRASS := 0
const ASPHALT := 1
const GRAVEL := 2
const MAGREDI := 3
const FIELD := 4
const WATER := 5
const DEEP_WATER := 6
const WOODS := 7
const TOWN := 8
const TRACK := 9

const NAMES := ["grass", "asphalt", "gravel", "magredi", "field", "water", "deep water", "woods", "town", "track"]

const TABLE := {
	GRASS:      {"grip": 0.74, "drag": 0.9, "accel": 0.9, "rough": 0.25, "offroad": true},
	ASPHALT:    {"grip": 1.00, "drag": 0.0, "accel": 1.00, "rough": 0.00, "offroad": false},
	GRAVEL:     {"grip": 0.62, "drag": 1.3, "accel": 0.85, "rough": 0.60, "offroad": true},
	MAGREDI:    {"grip": 0.68, "drag": 1.0, "accel": 0.9, "rough": 0.50, "offroad": true},
	FIELD:      {"grip": 0.66, "drag": 1.5, "accel": 0.85, "rough": 0.35, "offroad": true},
	WATER:      {"grip": 0.55, "drag": 0.8, "accel": 0.85, "rough": 0.30, "offroad": true},
	DEEP_WATER: {"grip": 0.45, "drag": 0.8, "accel": 0.8, "rough": 0.30, "offroad": true},
	WOODS:      {"grip": 0.70, "drag": 1.2, "accel": 0.9, "rough": 0.40, "offroad": true},
	TOWN:       {"grip": 0.95, "drag": 0.2, "accel": 1.00, "rough": 0.05, "offroad": false},
	TRACK:      {"grip": 0.78, "drag": 0.6, "accel": 0.95, "rough": 0.40, "offroad": true},
}


static func get_params(id: int) -> Dictionary:
	return TABLE.get(id, TABLE[ASPHALT])
