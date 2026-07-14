extends Resource
class_name PlayerSkin

## Один скин = один набор текстур для energy_core.gdshader. Чтобы добавить
## новый скин позже — Правой кнопкой в файловой системе Godot → New Resource →
## PlayerSkin, назначить текстуры, сохранить как .tres, и передать в
## Player.apply_skin(). Никакого кода менять не придётся.

@export var albedo_texture: Texture2D
@export var normal_texture: Texture2D
@export var emission_mask_texture: Texture2D

## Цвет "потухших" энергетических участков в покое — под тёмный металл один
## скин может быть почти чёрным, под лёд/кристалл — тёмно-синим, и т.д.
@export var dormant_tint: Color = Color(0.06, 0.05, 0.05)
