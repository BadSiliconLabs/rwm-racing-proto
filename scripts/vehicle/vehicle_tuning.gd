## All the knobs that define how a car feels. Save variants as .tres files
## (e.g. "heavy_truck.tres", "nimble_kart.tres") and assign per car.
## Values are mostly expressed as accelerations / rates so they are
## independent of the car's mass.
class_name VehicleTuning
extends Resource

@export_group("Body")
@export var mass: float = 1200.0
@export var center_of_mass_offset := Vector3(0.0, -0.35, 0.05)
@export var extra_gravity: float = 8.0          ## m/s² added on top of world gravity (less floaty)
@export var air_extra_gravity: float = 4.0       ## additional m/s² while airborne

@export_group("Suspension")
@export var suspension_rest_length: float = 0.45
@export var wheel_radius: float = 0.38
@export var suspension_frequency: float = 2.2    ## Hz, higher = stiffer
@export var suspension_damping: float = 0.45     ## damping ratio (0..1)
@export var max_drivable_slope_deg: float = 55.0  ## steeper hits (walls/kerbs) don't count as ground
@export var max_suspension_force_mult: float = 4.0  ## cap, multiples of the wheel's static load

@export_group("Engine")
@export var max_speed: float = 42.0              ## m/s (~150 km/h)
@export var acceleration: float = 16.0           ## m/s² at standstill
@export var accel_curve_exp: float = 1.6         ## how quickly accel fades near top speed
@export var reverse_max_speed: float = 12.0
@export var reverse_acceleration: float = 12.0
@export var brake_deceleration: float = 28.0
@export var coast_deceleration: float = 4.0
@export var air_drag: float = 0.0015             ## quadratic drag coefficient (per metre)
@export var downforce: float = 0.012             ## m/s² per (m/s)²

@export_group("Steering")
@export var max_yaw_rate: float = 2.6            ## rad/s at low-mid speed
@export var high_speed_yaw_rate: float = 1.35    ## rad/s at max speed
@export var steer_full_speed: float = 9.0        ## below this speed yaw scales down (no turning on the spot)
@export var yaw_response: float = 9.0            ## how fast actual yaw rate chases target (1/s)
@export var steer_smoothing: float = 10.0        ## input slew rate (1/s), keyboard feels analog
@export var steer_return_smoothing: float = 16.0

@export_group("Grip")
@export var lateral_grip: float = 9.0            ## 1/s, how fast sideways velocity is killed
@export var drift_lateral_grip: float = 1.6
@export var air_lateral_grip: float = 0.0

@export_group("Drift")
@export var drift_min_speed: float = 11.0
@export var drift_turn_base: float = 0.95        ## rad/s the PATH turns with neutral steer
@export var drift_turn_steer: float = 0.65       ## +/- rad/s from steering into / out of the drift
@export var drift_slip_angle: float = 0.42       ## rad, body angle vs. path (~24°)
@export var drift_slip_steer: float = 0.18       ## rad, extra/less slip from steering
@export var drift_angle_response: float = 7.0    ## how fast the body settles onto the slip angle
@export var drift_speed_keep: float = 0.985      ## fraction of throttle force kept while drifting
@export var drift_charge_rate: float = 1.0       ## charge/s (scaled by how hard you are steering in)
@export var drift_boost_levels := PackedFloat32Array([0.9, 1.9, 3.0])  ## charge thresholds
@export var drift_boost_times := PackedFloat32Array([0.6, 1.0, 1.5])   ## mini-turbo seconds per level
@export var drift_boost_meter_gain: float = 0.18 ## boost meter gained per second of drifting

@export_group("Boost")
@export var boost_enabled: bool = true
@export var boost_acceleration: float = 26.0
@export var boost_max_speed_bonus: float = 14.0
@export var boost_consumption: float = 0.33      ## meter/s
@export var boost_regen: float = 0.03            ## meter/s passive

@export_group("Air")
@export var air_pitch_control: float = 0.0       ## rad/s² from throttle/brake in the air (0 = off; holding gas shouldn't nosedive)
@export var air_yaw_control: float = 3.0         ## rad/s² from steer while airborne
@export var air_self_right: float = 5.0          ## spring that levels the car in the air
@export var landing_assist_distance: float = 10.0 ## within this height, level to the ground below instead of world-up
@export var air_angular_damping: float = 1.5

@export_group("Surfaces & water")
@export var offroad_grip_blend: float = 0.0      ## 0 = stock tyres, 1 = off-road grip equals asphalt
@export var offroad_drag_mult: float = 1.0       ## multiplier on surface rolling resistance off-road
@export var onroad_grip_mult: float = 1.0        ## chunky tyres give a little grip away on asphalt
@export var offroad_accel_blend: float = 0.0     ## 4x4: 0 = surface saps traction, 1 = full pull on any surface
@export var slope_assist: float = 0.0            ## extra pull up loose slopes (fraction of the gravity pull-back)
@export var rough_drag_mult: float = 1.0         ## multiplier on the drag of rough surfaces (stones, rocks)
@export var crop_drag_mult: float = 1.0          ## multiplier on the push-back of standing crops
@export var flood_depth: float = 0.55            ## water deeper than this (m) makes the engine struggle
@export var water_drag: float = 0.9              ## 1/s of speed-proportional drag per metre of water depth

@export_group("Strange parts")
@export var tree_ram: float = 0.0               ## 1 = trees fall over when hit fast enough
@export var tree_ram_speed: float = 4.5         ## m/s (about 16 km/h) needed to knock a tree down
@export var flight_power: float = 0.0           ## 1 = hold FLY to rise
@export var flight_climb: float = 7.0           ## m/s climb rate
@export var flight_ceiling: float = 90.0        ## m above the ground

@export_group("Wind")
@export var wind_exposure: float = 1.0           ## how much gusts push the car (tall boxy cars: more)

@export_group("Fuel & heat")
@export var fuel_capacity: float = 20.0          ## litres
@export var fuel_idle_rate: float = 0.002        ## l/s with the engine idling
@export var fuel_throttle_rate: float = 0.026    ## l/s at full throttle
@export var limp_max_speed: float = 4.5          ## m/s when out of fuel / engine dead
@export var limp_acceleration: float = 2.5

@export_group("Damage")
@export var damage_enabled: bool = true          ## parts wear from crashes, landings, rough ground
@export var impact_damage_threshold: float = 3.5 ## m/s of sudden velocity change before parts take damage
@export var impact_damage_mult: float = 1.0
@export var landing_damage_threshold: float = 9.0
@export var landing_damage_mult: float = 1.0
@export var rough_damage_mult: float = 1.0       ## wear from fast driving on rough ground

@export_group("Recovery")
@export var auto_reset_after: float = 2.0        ## seconds upside-down / on its side before auto respawn
