@tool
class_name HFStatusStrip
extends HBoxContainer
## The Console's overall lamp, parked in the 3D viewport toolbar.
##
## The Console is a bottom panel, closed most of the time while you are actually
## building. A dashboard you have to open to read is a dashboard nobody opens,
## so the one thing worth glancing at — is anything wrong — stays beside the
## viewport, and clicking it opens the panel that explains why. While that panel
## is open the lamp hides itself: the header states the same count, and two
## copies of one status read as two different problems.

const HFStatusBoardType = preload("../hf_status_board.gd")
const HFStatusLampType = preload("hf_status_lamp.gd")
const HFTranslationType = preload("res://addons/hammerforge/hf_translation.gd")

## Slower than the Console's own beat. Nothing here is read closely, and unlike
## the Console's poll this one runs whether or not the Console is open.
const POLL_SECONDS := 2.0
## The summary rewrites itself every poll — "All good" one moment, "3 problems,
## 2 to review" the next — and the 3D viewport toolbar is a plain HBoxContainer,
## so a label that sizes to its text drags everything to its right along the bar
## while you build. Wide enough for the ordinary summaries, fixed so the bar
## holds still; anything longer trims with an ellipsis, and the tooltip carries
## the numbers.
const LABEL_WIDTH := 170.0
## Matches the shortcut HUD beside it and the dock tool strip: 14 px text on a
## 30 px row, or the two controls in that bar stand at different heights.
const FONT_SIZE := 14
const ROW_HEIGHT := 30.0

signal console_requested

var _lamp: HFStatusLamp = null
var _button: Button = null
var _poll: Timer = null
var _base_control: Control = null
## Supplies the summary. The Console owns the evaluation, so the strip and the
## board can never disagree about what colour the level is.
var _source = null


func _init() -> void:
	name = "HFStatusStrip"
	add_theme_constant_override("separation", 3)

	_lamp = HFStatusLampType.new()
	_lamp.custom_minimum_size = Vector2(18, 18)
	_lamp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	add_child(_lamp)

	_button = Button.new()
	_button.flat = true
	_button.focus_mode = Control.FOCUS_NONE
	_button.text = "HammerForge"
	_button.add_theme_font_size_override("font_size", FONT_SIZE)
	_button.custom_minimum_size = Vector2(LABEL_WIDTH, ROW_HEIGHT)
	_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_button.clip_text = true
	_button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_button.pressed.connect(func(): console_requested.emit())
	add_child(_button)

	_poll = Timer.new()
	_poll.wait_time = POLL_SECONDS
	_poll.autostart = true
	_poll.timeout.connect(refresh)
	add_child(_poll)


func _ready() -> void:
	refresh()


## Point the strip at the Console panel, which owns the evaluation.
func set_source(source) -> void:
	_source = source
	refresh()


func set_theme_source(base_control: Control) -> void:
	_base_control = base_control
	if _lamp:
		_lamp.theme_source = base_control
	refresh()


func refresh() -> void:
	if _source == null or not is_instance_valid(_source):
		return
	if not _source.has_method("compute_summary"):
		return
	var summary: Dictionary = _source.compute_summary()
	var severity := int(summary.get("severity", HFStatusBoardType.Severity.UNKNOWN))
	if _lamp:
		_lamp.severity = severity
	var label := str(summary.get("label", ""))
	if _button.text != label:
		_button.text = label
	_button.add_theme_color_override(
		"font_color", HFStatusLampType.color_for(severity, _base_control)
	)
	_button.tooltip_text = (
		HFTranslationType
		. t(
			"HammerForge: {status}. Click to open the Console.\n{ok} fine, {warn} to review, {problem} problem(s)."
		)
		. format(
			{
				"status": label,
				"ok": int(summary.get("ok", 0)),
				"warn": int(summary.get("warn", 0)),
				"problem": int(summary.get("problem", 0)),
			}
		)
	)
