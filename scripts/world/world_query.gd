## What the vehicle simulation is allowed to ask the world. The default answers
## describe a flat, dry, windless asphalt world (used by the old test track).
## SliceWorld overrides these from the baked map data.
class_name WorldQuery
extends RefCounted


func surface_at(_x: float, _z: float) -> int:
	return Surfaces.ASPHALT


## Height of the water surface at (x, z), or -INF when dry.
func water_level_at(_x: float, _z: float) -> float:
	return -INF


## Wind as an acceleration (m/s²) for a car-sized object. `time` is sim time in seconds.
func wind_at(_pos: Vector3, _time: float) -> Vector3:
	return Vector3.ZERO
