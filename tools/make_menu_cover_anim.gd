extends SceneTree
## Builds the animated main-menu cover: a sprite sheet of FRAMES frames (COLS x ROWS grid,
## each 960x540) from the still art, looping seamlessly every FRAMES / FPS seconds:
##   - rain: two layers of falling streaks, slanted like the painted rain
##   - the hero breathing: head and shoulders rise 1 px and settle back once per loop
##   - ripples: rings spreading where drops hit the puddles
##   - the storm sky flickering softly (a double flash, mostly in the clouds)
## Re-run after changing the art or the settings below:
##   /Applications/Godot.app/Contents/MacOS/Godot --headless --path . -s tools/make_menu_cover_anim.gd
## main_menu.gd plays the sheet (keep its COLS/ROWS/FRAMES/FPS in sync).

const SRC := "res://assets/ui/main_menu/main_forest.png"
const OUT := "res://assets/ui/main_menu/main_cover_anim.png"
const SIZE := Vector2i(960, 540)
const COLS := 6
const ROWS := 4
const FRAMES := 24
const SEED := 7

# --- rain: [count, length range, alpha, loops per cycle (speed)] ---------------------------
const RAIN_LAYERS := [
	{"count": 360, "len": Vector2(6, 10), "alpha": 0.34, "speed": 2},   # far: short, faint
	{"count": 150, "len": Vector2(14, 24), "alpha": 0.58, "speed": 3}, # near: long, brighter
]
const RAIN_SLANT := -0.22  # x change per px of fall (the painted rain leans this way)
const RAIN_COLOR := Color8(205, 220, 232)

# --- hero breathing --------------------------------------------------------------------------
## Head to belt: this block rises 1 px during the inhale.
const HERO_UPPER := Rect2i(412, 379, 51, 48)
## Frames (of FRAMES) the chest is raised: middle third of the loop, eased by the 1 px step.
const INHALE := Vector2i(7, 17)

# --- puddle ripples --------------------------------------------------------------------------
const PUDDLE_AREA := Rect2i(250, 455, 460, 85)  # where puddles are searched
const PUDDLE_MIN_LUMA := 0.42
const RIPPLES := 56
const RIPPLE_LIFE := 6  # frames
const RIPPLE_SIZE := Vector2(4.0, 7.0)  # final x radius (px); rings are flat ellipses
const RIPPLE_COLOR := Color8(240, 246, 252)  # brighter than the water, which is already light

# --- sky flash ------------------------------------------------------------------------------
const SKY_AREA := Rect2i(380, 0, 370, 290)  # the cloud gap between the trees
## Flash strength per frame (0 = none); a double flicker, then a fade.
const FLASH := {9: 0.45, 10: 0.12, 11: 0.9, 12: 0.5, 13: 0.22, 14: 0.08}
const FLASH_SKY := 0.38     # brightening of the clouds at full flash
const FLASH_GLOBAL := 0.05  # the whole scene lights up a little
const FLASH_TINT := Color8(214, 226, 255)
const SKY_BLUR := 4  # box-blur radius for the sky mask (no speckle in the flash)

var _rng := RandomNumberGenerator.new()


func _init() -> void:
	_rng.seed = SEED
	var src := Image.load_from_file(ProjectSettings.globalize_path(SRC))
	src.convert(Image.FORMAT_RGBA8)
	src.resize(SIZE.x, SIZE.y, Image.INTERPOLATE_LANCZOS)
	var sky := _sky_mask(src)
	var puddles := _puddle_pixels(src)
	print("puddle pixels: ", puddles.size())
	var drops := _make_drops()
	var ripples := []
	for i in RIPPLES:
		ripples.append({"at": puddles[_rng.randi() % puddles.size()], "start": _rng.randi() % FRAMES,
			"size": _rng.randf_range(RIPPLE_SIZE.x, RIPPLE_SIZE.y)})

	var sheet := Image.create(SIZE.x * COLS, SIZE.y * ROWS, false, Image.FORMAT_RGBA8)
	for f in FRAMES:
		var img := src.duplicate()
		_breathe(img, src, f)
		if FLASH.has(f):
			_flash(img, sky, FLASH[f])
		_ripples(img, ripples, f)
		_rain(img, drops, f)
		sheet.blit_rect(img, Rect2i(Vector2i.ZERO, SIZE), Vector2i(f % COLS, f / COLS) * SIZE)
	sheet.save_png(ProjectSettings.globalize_path(OUT))
	print("wrote ", OUT)
	quit()


## Sky = low-saturation grey/blue pixels in the gap between the trees, soft-weighted
## towards the top (the clouds), 0..1.
func _sky_mask(img: Image) -> PackedFloat32Array:
	var m := PackedFloat32Array()
	m.resize(SIZE.x * SIZE.y)
	for y in range(SKY_AREA.position.y, SKY_AREA.end.y):
		var fade_y := 1.0 - float(y - SKY_AREA.position.y) / SKY_AREA.size.y
		for x in range(SKY_AREA.position.x, SKY_AREA.end.x):
			var c := img.get_pixel(x, y)
			var sat := maxf(c.r, maxf(c.g, c.b)) - minf(c.r, minf(c.g, c.b))
			if sat > 0.14 or c.g > c.b + 0.04:  # green foliage
				continue
			var edge := minf(x - SKY_AREA.position.x, SKY_AREA.end.x - x) / 80.0
			m[y * SIZE.x + x] = clampf(edge, 0.0, 1.0) * fade_y * clampf(c.get_luminance() * 2.5, 0.2, 1.0)
	for i in 2:
		m = _box_blur(m, SKY_AREA.grow(SKY_BLUR * 2).intersection(Rect2i(Vector2i.ZERO, SIZE)), SKY_BLUR)
	return m


func _box_blur(m: PackedFloat32Array, area: Rect2i, r: int) -> PackedFloat32Array:
	var tmp := m.duplicate()
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var sum := 0.0
			for k in range(-r, r + 1):
				sum += m[y * SIZE.x + clampi(x + k, 0, SIZE.x - 1)]
			tmp[y * SIZE.x + x] = sum / (2 * r + 1)
	var out := tmp.duplicate()
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			var sum := 0.0
			for k in range(-r, r + 1):
				sum += tmp[clampi(y + k, 0, SIZE.y - 1) * SIZE.x + x]
			out[y * SIZE.x + x] = sum / (2 * r + 1)
	return out


## Bright, bluish-grey pixels near the bottom: the water in the puddles.
func _puddle_pixels(img: Image) -> Array:
	var out := []
	for y in range(PUDDLE_AREA.position.y, PUDDLE_AREA.end.y):
		for x in range(PUDDLE_AREA.position.x, PUDDLE_AREA.end.x):
			var c := img.get_pixel(x, y)
			if c.get_luminance() >= PUDDLE_MIN_LUMA and c.b >= c.r and c.b >= c.g - 0.03:
				out.append(Vector2i(x, y))
	return out


func _make_drops() -> Array:
	var drops := []
	for layer in RAIN_LAYERS:
		for i in layer.count:
			drops.append({"x": _rng.randf() * SIZE.x, "y": _rng.randf(),
				"len": _rng.randf_range(layer.len.x, layer.len.y),
				"alpha": layer.alpha * _rng.randf_range(0.6, 1.2), "speed": layer.speed})
	return drops


## Each drop falls along a fixed slanted line and re-enters at the top, travelling a whole
## number of screen heights per loop, so the last frame flows into the first.
func _rain(img: Image, drops: Array, f: int) -> void:
	for d in drops:
		var span: float = SIZE.y + d.len
		var y: float = fposmod(d.y * span + float(f) / FRAMES * d.speed * span, span) - d.len
		var x0: float = d.x + RAIN_SLANT * (y + d.len)
		var steps := int(d.len)
		for s in steps:
			var py := int(y) + s
			var px := int(round(x0 + RAIN_SLANT * s))
			px = posmod(px, SIZE.x)
			if py < 0 or py >= SIZE.y:
				continue
			var a: float = d.alpha * (0.35 + 0.65 * float(s) / steps)  # brighter head
			img.set_pixel(px, py, img.get_pixel(px, py).lerp(RAIN_COLOR, a))


func _breathe(img: Image, src: Image, f: int) -> void:
	if f < INHALE.x or f >= INHALE.y:
		return
	# head..belt moves up 1 px; the belt row stays, so the chest reads as filling out
	img.blit_rect(src, HERO_UPPER, HERO_UPPER.position - Vector2i(0, 1))


func _flash(img: Image, sky: PackedFloat32Array, k: float) -> void:
	for y in SIZE.y:
		for x in SIZE.x:
			var c := img.get_pixel(x, y)
			var s := sky[y * SIZE.x + x] * FLASH_SKY + FLASH_GLOBAL
			img.set_pixel(x, y, c.lerp(FLASH_TINT, s * k))


func _ripples(img: Image, ripples: Array, f: int) -> void:
	for r in ripples:
		var age := posmod(f - r.start, FRAMES)
		if age >= RIPPLE_LIFE:
			continue
		var t := float(age + 1) / RIPPLE_LIFE
		var rx: float = 1.0 + (r.size - 1.0) * sqrt(t)  # spreads fast, then slows
		var ry := maxf(rx * 0.35, 0.8)
		var a := 1.0 - t * 0.7
		var at: Vector2i = r.at
		var done := {}
		for i in 40:
			var ang := TAU * i / 40.0
			var p := Vector2i(roundi(at.x + cos(ang) * rx), roundi(at.y + sin(ang) * ry))
			if done.has(p) or p.x < 0 or p.y < 0 or p.x >= SIZE.x or p.y >= SIZE.y:
				continue
			done[p] = true
			img.set_pixel(p.x, p.y, img.get_pixel(p.x, p.y).lerp(RIPPLE_COLOR, a))
		if age == 0:  # the drop itself, splashing up
			for dy in range(1, 3):
				var p := at - Vector2i(0, dy)
				img.set_pixel(p.x, p.y, img.get_pixel(p.x, p.y).lerp(RIPPLE_COLOR, 0.6))
