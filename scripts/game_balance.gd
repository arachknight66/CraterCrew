class_name GameBalance
extends Resource

@export var world_width: int = 1600
@export var world_height: int = 780
@export var terrain_floor: float = 750.0
@export var rounds: int = 10
@export var movement_per_turn: float = 80.0
@export var tank_half_width: float = 20.0
@export var tank_height: float = 22.0
@export var max_climb_degrees: float = 35.0
@export var gravity: float = 300.0
@export var maximum_launch_speed: float = 760.0
@export var maximum_wind: float = 25.0
@export var fixed_step: float = 1.0 / 120.0
@export var maximum_shot_duration: float = 20.0
# All simulation dimensions and material coefficients live here.
@export var projectile_radius: float = 3.0
@export var muzzle_height: float = 24.0
@export var barrel_length: float = 32.0
@export var tank_gravity: float = 560.0
@export var tank_drive_speed: float = 110.0
@export var tank_max_tilt_degrees: float = 42.0
@export var tank_settle_angular_speed: float = 2.8
@export var maximum_settle_duration: float = 4.0
@export var skipper_restitution: float = 0.62
@export var skipper_tangent_retention: float = 0.88
@export var roller_friction: float = 0.16
@export var roller_impact_retention: float = 0.8
@export var roller_fuse: float = 1.3
@export var burrow_speed: float = 180.0
@export var burrow_distance: float = 45.0
@export var scatter_spread_speed: float = 105.0
@export var initial_ammo: Array[int] = [3, 2, 2, 1, 1, 1]
@export var weapon_names: Array[String] = ["Shell", "Heavy Shell", "Scatter Shell", "Burrower", "Roller", "Skipper"]
@export var blast_radii: Array[float] = [48.0, 70.0, 32.0, 55.0, 55.0, 55.0]
@export var maximum_points: Array[int] = [60, 90, 30, 75, 75, 75]
