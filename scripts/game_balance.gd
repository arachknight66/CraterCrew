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
@export var initial_ammo: Array[int] = [3, 2, 2, 1, 1, 1]
@export var weapon_names: Array[String] = ["Shell", "Heavy Shell", "Scatter Shell", "Burrower", "Roller", "Skipper"]
@export var blast_radii: Array[float] = [48.0, 70.0, 32.0, 55.0, 55.0, 55.0]
@export var maximum_points: Array[int] = [60, 90, 30, 75, 75, 75]
