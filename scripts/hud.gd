extends CanvasLayer

## Перетащи сюда узел Player в инспекторе (поле Player Path)
@export var player_path: NodePath

@onready var _player: CharacterBody3D = get_node(player_path)
@onready var _bar: ProgressBar = $ImpulseBarContainer/ImpulseBar
@onready var _label: Label = $ImpulseBarContainer/ImpulseLabel

func _ready() -> void:
	_bar.max_value = 1.0

func _process(_delta: float) -> void:
	if not _player:
		return

	var display: Dictionary = _player.get_charge_display()
	_bar.value = display["ratio"]
	_label.text = display["label"]
