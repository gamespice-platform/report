class_name GSReport
extends Node

## The report node: it feeds the evidence ring, checks and rate-limits a submitted report, and emits it. It does not send anything: connect [signal submitted] to GameSpice Moderation's intake or to your own client for the TMC backbone.

## A report passed every check. [param report] is the form plus its evidence.
signal submitted(report: Dictionary)
## A report was refused. [param reason] is the message a player can be shown.
signal rejected(reason: String, code: String)

## The registry name a scoreboard's row menu (GameSpice Menu) finds this node by, to call [method submit] with a player report.
const SERVICE := &"gs_report"

@export var config: GSReportConfig = null
## Register under [constant SERVICE] on entering the tree.
@export var register_service: bool = true

var form: GSReportForm
var evidence: GSReportEvidenceRing
var limiter: GSReportLimiter
## Reports passed but not yet delivered; the game drains it with peek/ack.
var outbox: GSReportOutbox

var _count: int = 0


func _ready() -> void:
	if config == null:
		config = GSReportConfig.new()
	form = GSReportForm.new(config)
	evidence = GSReportEvidenceRing.new(config.evidence_lines)
	limiter = GSReportLimiter.new(config)
	outbox = GSReportOutbox.new(config.outbox_max)
	if register_service and is_inside_tree() and not Engine.is_editor_hint():
		GSRegistry.register(SERVICE, self)


## Adds a line to the evidence ring; the game's log handler calls this.
func log_line(line: String) -> void:
	if evidence == null:
		_ready()
	evidence.add(line)


## Checks, rate-limits and emits one report. Returns a GSResult whose value is the report dictionary.
func submit(fields: Dictionary, now: float = -1.0) -> GSResult:
	if form == null:
		_ready()
	var r := _submit(fields, now)
	if r.ok:
		submitted.emit(r.value)
	else:
		rejected.emit(r.error.message, r.error.code)
	return r


func count() -> int:
	return _count


func _submit(fields: Dictionary, now: float) -> GSResult:
	if not config.enabled:
		return GSResult.fail(GSError.CODE_STATE, "reporting is switched off")
	var built := form.build(fields)
	if not built.ok:
		return built
	var f: Dictionary = built.value
	var key := "%s|%s|%s" % [f["kind"], f["target"], f["text"]]
	var allowed := limiter.check(f["reporter"], key, now)
	if not allowed.ok:
		return allowed
	if config.outbox_max > 0 and outbox.size() >= config.outbox_max:
		return GSResult.fail(GSError.CODE_QUOTA, "report outbox is full (%d); reports are waiting to be delivered" % config.outbox_max)
	limiter.record(f["reporter"], key, now)
	_count += 1
	var report: Dictionary = f.duplicate()
	report["id"] = _count
	report["evidence"] = evidence.snapshot()
	if not config.include_screenshot:
		report["evidence"]["screenshot"] = ""
	if not config.include_replay:
		report["evidence"]["replay"] = ""
	outbox.push(report)
	return GSResult.success(report)
