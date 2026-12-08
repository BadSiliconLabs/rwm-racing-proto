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
var crop_grid: PackedByteArray    ## per height cell: crop type (1 maize, 2 wheat, 3 soy), row angle, shade
var trampled: PackedByteArray      ## per height cell: 1 once a car has driven through the crop (world state)
var felled := {}                   ## tree key -> true: trees knocked down by a car (world state)


## Stable id of the tree at (x, z) (trees.bin positions), for `felled`.
static func tree_key(x: float, z: float) -> Vector2i:
	return Vector2i(int(round(x * 10.0)), int(round(z * 10.0)))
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
	if FileAccess.file_exists(DIR + "crop_grid.bin"):
		crop_grid = FileAccess.get_file_as_bytes(DIR + "crop_grid.bin")
	trampled = PackedByteArray()
	trampled.resize(grid * grid)
	return heights.size() == grid * grid and surface.size() == surf_size * surf_size


## The real lat/lon the map is centred on (older bakes: the original centre).
func centre() -> Array:
	return meta.get("centre", [46.11, 12.87])


## How far (game metres, x/z) a point saved on a map with `old_centre` moves
## on this map, so saves and edits stay on the same real place.
func shift_from(old_centre: Array) -> Vector2:
	var c := centre()
	if old_centre.size() != 2 or (is_equal_approx(float(old_centre[0]), float(c[0])) and is_equal_approx(float(old_centre[1]), float(c[1]))):
		return Vector2.ZERO
	var m: Array = meta.get("m_per_deg", [2048.0 / 0.26, 2048.0 / 0.18])
	return Vector2((float(old_centre[1]) - float(c[1])) * float(m[0]), (float(c[0]) - float(old_centre[0])) * float(m[1]))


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


# --- crops ----------------------------------------------------------------------------
const CROP_TOP := [0.0, 2.3, 0.95, 0.65]     ## highest canopy (incl. variation) per crop type
const TRAMPLE_TOLERANCE := 0.5                ## m above the crop top that still flattens it


## Flatten the crops under these points (the underside of a car). A point
## flattens a crop when it is lower than the crop's top plus a tolerance, so a
## car bouncing a little above the ground still mows its way through.
## Returns the height cells that changed.
func trample(points: Array) -> Array[Vector2i]:
	var changed: Array[Vector2i] = []
	if crop_grid.is_empty():
		return changed
	for p in points:
		var ix := int((p.x + half) / spacing)
		var iz := int((p.z + half) / spacing)
		if ix < 0 or iz < 0 or ix >= grid - 1 or iz >= grid - 1:
			continue
		var i := iz * grid + ix
		var t := crop_grid[i * 3]
		if t == 0 or trampled[i] != 0:
			continue
		if p.y - height_at(p.x, p.z) > CROP_TOP[t] + TRAMPLE_TOLERANCE:
			continue
		if true:
			trampled[i] = 1
			changed.append(Vector2i(ix, iz))
	return changed


## Remove crops within `margin` of a rotated box footprint (centre, basis, half size).
func clear_crops_around(centre: Vector3, basis: Basis, half_x: float, half_z: float, margin: float) -> void:
	if crop_grid.is_empty():
		return
	var r := Vector2(half_x + margin, half_z + margin).length()
	var ax := basis.x.normalized()
	var az := basis.z.normalized()
	var i0 := clampi(int((centre.x - r + half) / spacing), 0, grid - 1)
	var i1 := clampi(int((centre.x + r + half) / spacing) + 1, 0, grid - 1)
	var k0 := clampi(int((centre.z - r + half) / spacing), 0, grid - 1)
	var k1 := clampi(int((centre.z + r + half) / spacing) + 1, 0, grid - 1)
	for iz in range(k0, k1 + 1):
		for ix in range(i0, i1 + 1):
			var p := Vector3((ix + 0.5) * spacing - half, 0, (iz + 0.5) * spacing - half) - Vector3(centre.x, 0, centre.z)
			var ox := maxf(absf(p.dot(ax)) - half_x, 0.0)
			var oz := maxf(absf(p.dot(az)) - half_z, 0.0)
			if ox * ox + oz * oz <= margin * margin:
				crop_grid[(iz * grid + ix) * 3] = 0


## Extra rolling resistance (m/s²) from crops: maize pushes back most.
func crop_drag_at(x: float, z: float) -> float:
	if crop_grid.is_empty():
		return 0.0
	var ix := clampi(int((x + half) / spacing), 0, grid - 1)
	var iz := clampi(int((z + half) / spacing), 0, grid - 1)
	var i := iz * grid + ix
	var t := crop_grid[i * 3]
	if t == 0:
		return 0.0
	if trampled[i] == 1:
		return 0.3
	return [0.0, 2.6, 1.2, 0.8][t]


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
