## Loads the baked slice (data/slice/*) and answers world queries:
## height, surface type, water level and wind. Shared by terrain streaming,
## the vehicle simulation, AI, landmarks and the radio.
class_name SliceWorld
extends WorldQuery

const DIR := "res://data/slice/"

var meta: Dictionary
var size: float            ## game metres per side
var grid: int              ## height vertices per side
var spacing: float         ## metres between height vertices
var surf_size: int
var heights: PackedFloat32Array
var water: PackedFloat32Array
var surface: PackedByteArray
var trees: PackedFloat32Array
var crops: PackedFloat32Array      ## crop row segments: x0, z0, x1, z1, type (1 maize, 2 wheat, 3 soy)
var half: float

## Set by TimeWeather; wind_at() reads these so the simulation stays a pure function of sim time.
var wind_dir := Vector3(0.7, 0, 0.7).normalized()
var wind_strength: float = 1.0   ## 0 = calm, 1 = normal gusts, 2+ = stormy


func load_data() -> bool:
	var f := FileAccess.open(DIR + "meta.json", FileAccess.READ)
	if f == null:
		push_error("SliceWorld: missing %smeta.json" % DIR)
		return false
	meta = JSON.parse_string(f.get_as_text())
	size = meta.game_size
	grid = int(meta.grid)
	spacing = meta.spacing
	surf_size = int(meta.surface_size)
	half = size * 0.5
	heights = FileAccess.get_file_as_bytes(DIR + "height.bin").to_float32_array()
	water = FileAccess.get_file_as_bytes(DIR + "water.bin").to_float32_array()
	surface = FileAccess.get_file_as_bytes(DIR + "surface.bin")
	trees = FileAccess.get_file_as_bytes(DIR + "trees.bin").to_float32_array()
	if FileAccess.file_exists(DIR + "crops.bin"):
		crops = FileAccess.get_file_as_bytes(DIR + "crops.bin").to_float32_array()
	return heights.size() == grid * grid and surface.size() == surf_size * surf_size


func poi(name: String) -> Dictionary:
	return meta.pois.get(name, {})


# --- grid access ---------------------------------------------------------------
func h_at_index(ix: int, iz: int) -> float:
	ix = clampi(ix, 0, grid - 1)
	iz = clampi(iz, 0, grid - 1)
	return heights[iz * grid + ix]


func height_at(x: float, z: float) -> float:
	var gx := (x + half) / spacing
	var gz := (z + half) / spacing
	var ix := int(floor(gx))
	var iz := int(floor(gz))
	var fx := gx - ix
	var fz := gz - iz
	var h00 := h_at_index(ix, iz)
	var h10 := h_at_index(ix + 1, iz)
	var h01 := h_at_index(ix, iz + 1)
	var h11 := h_at_index(ix + 1, iz + 1)
	return lerpf(lerpf(h00, h10, fx), lerpf(h01, h11, fx), fz)


func normal_at(x: float, z: float) -> Vector3:
	var e := spacing
	var hl := height_at(x - e, z)
	var hr := height_at(x + e, z)
	var hd := height_at(x, z - e)
	var hu := height_at(x, z + e)
	return Vector3(hl - hr, 2.0 * e, hd - hu).normalized()


func in_bounds(x: float, z: float, margin := 0.0) -> bool:
	return absf(x) < half - margin and absf(z) < half - margin


# --- WorldQuery ------------------------------------------------------------------
func surface_at(x: float, z: float) -> int:
	var px := clampi(int(x + half), 0, surf_size - 1)
	var pz := clampi(int(z + half), 0, surf_size - 1)
	return surface[pz * surf_size + px]


func water_level_at(x: float, z: float) -> float:
	var ix := clampi(int(round((x + half) / spacing)), 0, grid - 1)
	var iz := clampi(int(round((z + half) / spacing)), 0, grid - 1)
	var w := water[iz * grid + ix]
	return w if w > -999.0 else -INF


func water_at_index(ix: int, iz: int) -> float:
	ix = clampi(ix, 0, grid - 1)
	iz = clampi(iz, 0, grid - 1)
	return water[iz * grid + ix]


## Gusty wind: a steady push plus gusts that roll across the plain. Deterministic in time.
func wind_at(pos: Vector3, time: float) -> Vector3:
	if wind_strength <= 0.0:
		return Vector3.ZERO
	var phase := pos.dot(wind_dir) * 0.004
	var g := sin(time * 0.31 + phase) * 0.5 + sin(time * 0.83 + phase * 2.3 + 1.7) * 0.35 + sin(time * 1.9 + 0.4) * 0.15
	var gust := clampf(g, 0.0, 1.0)
	gust = gust * gust * 3.2
	return wind_dir * (0.25 + gust) * wind_strength
