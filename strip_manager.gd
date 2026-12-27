extends Node3D

@export var sheet_texture: Texture2D
@export var sheet_width: float = 2.0
@export var sheet_height: float = 3.0
@export var crease_u: PackedFloat32Array = [0.0, 0.5, 1.0]
@export var auto_frame_camera: bool = true

@export var show_crease_lines: bool = true
@export var crease_line_width: float = 0.025
@export var crease_dash_px: int = 8
@export var crease_gap_px: int = 8
@export var crease_line_color: Color = Color(1.0, 1.0, 1.0, 0.65)
@export var crease_line_z_offset: float = 0.015

var _crease_texture: Texture2D

var pivots: Array[Node3D] = []
var left_pivots: Array[Node3D] = []
var right_pivots: Array[Node3D] = []
var _fold_tinted_meshes: Dictionary = {}

func _ready() -> void:
	build_strips()		
	if auto_frame_camera:
		_ensure_camera_frames_sheet()
	
	fold_strip_doors(0, true, 1.0, 2)

func build_strips() -> void:
	for child in get_children():
		if child is Node3D and child.name.begins_with("Crease_"):
			child.queue_free()
	left_pivots.clear()
	right_pivots.clear()


	if crease_u.size() < 2:
		push_warning("crease_u needs at least 2 values.")
		return
		
	# Match sheet width to texture aspect ratio
	if sheet_texture != null:
		var tex_size := sheet_texture.get_size()
		if tex_size.y > 0.0:
			sheet_width = sheet_height * (tex_size.x / tex_size.y)
	else:
		sheet_width = sheet_height * (2.0 / 3.0) # Fallback aspect ratio

	for i in range(crease_u.size() - 1):
		var u0 := crease_u[i]
		var u1 := crease_u[i + 1]
		var u05: float = (u0 + u1) * 0.5
		var total_width: float = (u1 - u0) * sheet_width
		var half_width: float = total_width * 0.5
		if half_width <= 0.0:
			continue
		var fallback_color := Color.from_hsv(float(i) / maxf(crease_u.size() - 1, 1), 0.65, 0.95)

		var pivot := Node3D.new()
		pivot.name = "Crease_%d" % i
		pivot.position = Vector3((u0 - 0.5) * sheet_width, 0.0, 0.0)
		add_child(pivot)
		
		if show_crease_lines and i > 0:
			_add_crease_line(pivot)

		# Left door: pivot at u0, mesh spans [u0, u05] to the right
		var left_pivot := Node3D.new()
		left_pivot.name = "LeftPivot_%d" % i
		left_pivot.position = Vector3((u0 - 0.5) * sheet_width, 0.0, 0.0)
		add_child(left_pivot)

		var left_mesh := _make_strip_half("LeftMesh", u0, u05, half_width, fallback_color)
		left_mesh.position = Vector3(half_width * 0.5, 0.0, 0.0)
		left_pivot.add_child(left_mesh)

		# Right door: pivot at u1, mesh spans [u05, u1] to the left
		var right_pivot := Node3D.new()
		right_pivot.name = "RightPivot_%d" % i
		right_pivot.position = Vector3((u1 - 0.5) * sheet_width, 0.0, 0.0)
		add_child(right_pivot)

		var right_mesh := _make_strip_half("RightMesh", u05, u1, half_width, fallback_color)
		right_mesh.position = Vector3(-half_width * 0.5, 0.0, 0.0)
		right_pivot.add_child(right_mesh)

		left_pivots.append(left_pivot)
		right_pivots.append(right_pivot)

		pivots.append(pivot)

	print("Built %d strips" % pivots.size())

func fold_strip_doors(strip_index: int, closed: bool, fold_sign: float = 1.0, duration: float = 0.3) -> void:
	if strip_index < 0 or strip_index >= left_pivots.size():
		return
	
	var u0 := crease_u[strip_index]
	var u1 := crease_u[strip_index + 1]
	var u05: float = (u0 + u1) * 0.5
	var lp := left_pivots[strip_index]
	var rp := right_pivots[strip_index]
	var lm := lp.get_node_or_null("LeftMesh") as Node3D
	var rm := rp.get_node_or_null("RightMesh") as Node3D

	var left_target_y := (PI * fold_sign * 0.5) if closed else 0.0
	var right_target_y := (-PI * fold_sign * 0.5) if closed else 0.0
	var left_target_x = (u05 - 0.5) * sheet_width
	var right_target_x = (u05 - 0.5) * sheet_width
	
	var tween := create_tween().set_parallel(true)
	tween.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_IN_OUT)
	tween.tween_property(lp, "rotation:y", left_target_y, duration)
	tween.tween_property(lp, "position:x", left_target_x, duration)
	tween.tween_property(rp, "rotation:y", right_target_y, duration)
	tween.tween_property(rp, "position:x", right_target_x, duration)
	
	if lm:
		tween.tween_property(lm, "position:z", 0.015 if closed else 0.0, duration)
		_tween_fold_shading(tween, lm, closed, duration)
	if rm:
		tween.tween_property(rm, "position:z", -0.015 if closed else 0.0, duration)
		
func _ensure_camera_frames_sheet() -> void:
	var vp := get_viewport()
	if vp == null:
		return
	var cam := vp.get_camera_3d()
	if cam == null:
		cam = Camera3D.new()
		cam.name = "DebugCamera3D"
		add_child(cam)
	cam.position = Vector3(0.0, 0.0, max(sheet_width, sheet_height) * 1.4)
	cam.look_at(Vector3.ZERO, Vector3.UP)
#	
func _get_or_create_crease_texture() -> Texture2D:
	if _crease_texture != null:
		return _crease_texture

	var h: int = max(crease_dash_px + crease_gap_px, 2)
	var img := Image.create(1, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for y in range(crease_dash_px):
		img.set_pixel(0, y, Color(1, 1, 1, 1))

	var tex := ImageTexture.create_from_image(img)
	_crease_texture = tex
	return _crease_texture

func _add_crease_line(pivot: Node3D) -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2(crease_line_width, sheet_height)

	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.no_depth_test = false
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	mat.albedo_color = crease_line_color
	mat.albedo_texture = _get_or_create_crease_texture()

	# Repeat dashes vertically based on world height and dash period
	var period_world := 0.12
	mat.uv1_scale = Vector3(1.0, sheet_height / period_world, 1.0)

	var line := MeshInstance3D.new()
	line.name = "CreaseLine"
	line.mesh = quad
	line.material_override = mat
	# Slight Z push so it clears the sheet; add both front/back or toggle visibility on fold
	line.position = Vector3(0.0, 0.0, crease_line_z_offset)
	pivot.add_child(line)
	
func _make_strip_half(
	node_name: String,
	u_start: float,
	u_end: float,
	width: float,
	fallback_color: Color
) -> MeshInstance3D:
	var quad := QuadMesh.new()
	quad.size = Vector2(width, sheet_height)

	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if sheet_texture != null:
		mat.albedo_texture = sheet_texture
		mat.uv1_scale = Vector3(u_end - u_start, 1.0, 1.0)
		mat.uv1_offset = Vector3(u_start, 0.0, 0.0)
	else:
		mat.albedo_color = fallback_color

	var mesh_instance := MeshInstance3D.new()
	mesh_instance.name = node_name
	mesh_instance.mesh = quad
	mesh_instance.material_override = mat
	return mesh_instance

func _tween_fold_shading(
	tween: Tween,
	mesh_inst: MeshInstance3D,
	closed: bool,
	duration: float
) -> void:
	var mat := mesh_inst.material_override as StandardMaterial3D
	if mat == null:
		return

	# Isolate material once so flat/unfolded strips aren't affected
	if not _fold_tinted_meshes.has(mesh_inst.get_instance_id()):
		mat = mat.duplicate() as StandardMaterial3D
		mesh_inst.material_override = mat
		_fold_tinted_meshes[mesh_inst.get_instance_id()] = mat.albedo_color

	var base_color: Color = _fold_tinted_meshes[mesh_inst.get_instance_id()]
	# Slight crease darkening when folded; swap shading_mode only if you want real 3D lighting
	var fold_color := base_color.darkened(0.22) if closed else base_color
	tween.tween_property(mat, "albedo_color", fold_color, duration)	

	
