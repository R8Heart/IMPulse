extends Node

enum Tier { LOW, MID, HIGH }

@export var current_tier: Tier = Tier.MID:
	set(value):
		current_tier = value
		tier_changed.emit(value)

signal tier_changed(new_tier: Tier)
