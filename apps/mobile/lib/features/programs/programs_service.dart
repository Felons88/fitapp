/// F19 — specialized career training programs:
/// `GET  /v1/programs`                          (published template catalog)
/// `GET  /v1/programs/:id`                      (template + day tree)
/// `POST /v1/programs/:id/enroll`               `{id}` → 201 enrollment + plan
/// `POST /v1/programs/enrollments/:id/complete` (If-Match optimistic lock)
/// `POST /v1/programs/enrollments/:id/drop`     (If-Match optimistic lock)
/// (apps/api/src/routes-programs.ts).
///
/// Honest-labeling rule from the contract: `source_label == null` means the
/// program is general tactical conditioning, NOT an official test standard —
/// screens must render that distinction and never imply qualification.
///
/// Enroll is transactional server-side: it creates the enrollment plus a real
/// `plans`/`plan_days` tree in one shot, so the program shows up in
/// `GET /v1/plans` (and therefore in the Plans screen's substitution flow).
/// A second active enrollment for the same template is a 409 carrying the
/// current enrollment on [ApiError.conflictCurrent].
///
/// There is no `GET /v1/programs/enrollments` endpoint: the API surface is
/// enroll + terminal transitions only, so enrollment state lives in the
/// session that created it (or in the 409 `current`). The screens say so
/// honestly rather than fabricating an enrollment list.
library;

import '../../core/api/repsense_api.dart';
import '../offline/journal.dart' show newUuid;

/// `career_area` enum from the `ProgramCareerArea` contract.
abstract final class ProgramCareerAreas {
  static const military = 'military';
  static const firefighting = 'firefighting';
  static const lawEnforcement = 'law_enforcement';
  static const generalTactical = 'general_tactical';
}

/// `level` enum from the `ProgramLevel` contract.
abstract final class ProgramLevels {
  static const beginner = 'beginner';
  static const intermediate = 'intermediate';
  static const advanced = 'advanced';
}

/// `status` enum from the `ProgramEnrollmentStatus` contract.
abstract final class EnrollmentStatus {
  static const active = 'active';
  static const completed = 'completed';
  static const dropped = 'dropped';
}

/// A published program template (`ProgramTemplate` on the wire).
class ProgramTemplate {
  const ProgramTemplate({
    required this.id,
    required this.slug,
    required this.title,
    required this.careerArea,
    required this.description,
    this.sourceLabel,
    this.sourceVersion,
    required this.weeks,
    required this.level,
    required this.version,
  });

  final String id;
  final String slug;
  final String title;

  /// `military` | `firefighting` | `law_enforcement` | `general_tactical`.
  final String careerArea;
  final String description;

  /// Null = general conditioning, not an official test standard (F19).
  final String? sourceLabel;
  final String? sourceVersion;
  final int weeks;
  final String level;
  final int version;

  /// Whether the template claims an official standard — drives labeling.
  bool get hasSource => sourceLabel != null && sourceLabel!.isNotEmpty;

  factory ProgramTemplate.fromJson(Map<String, dynamic> j) => ProgramTemplate(
        id: j['id'] as String? ?? '',
        slug: j['slug'] as String? ?? '',
        title: j['title'] as String? ?? 'Untitled program',
        careerArea: j['career_area'] as String? ?? ProgramCareerAreas.generalTactical,
        description: j['description'] as String? ?? '',
        sourceLabel: j['source_label'] as String?,
        sourceVersion: j['source_version'] as String?,
        weeks: (j['weeks'] as num?)?.toInt() ?? 0,
        level: j['level'] as String? ?? ProgramLevels.beginner,
        version: (j['version'] as num?)?.toInt() ?? 0,
      );
}

/// One exercise inside a program day (`ProgramExercise`).
class ProgramExercise {
  const ProgramExercise({
    required this.name,
    required this.sets,
    required this.reps,
    required this.equipment,
  });

  final String name;
  final int sets;
  final int reps;
  final String equipment;

  factory ProgramExercise.fromJson(Map<String, dynamic> j) => ProgramExercise(
        name: j['name'] as String? ?? 'Exercise',
        sets: (j['sets'] as num?)?.toInt() ?? 0,
        reps: (j['reps'] as num?)?.toInt() ?? 0,
        equipment: j['equipment'] as String? ?? '',
      );
}

/// One training day in the template (`ProgramDay`). The server orders by
/// `week, day_index`; the list preserves that.
class ProgramDay {
  const ProgramDay({
    required this.id,
    required this.week,
    required this.dayIndex,
    required this.title,
    required this.exercises,
  });

  final String id;
  final int week;
  final int dayIndex;
  final String title;
  final List<ProgramExercise> exercises;

  factory ProgramDay.fromJson(Map<String, dynamic> j) => ProgramDay(
        id: j['id'] as String? ?? '',
        week: (j['week'] as num?)?.toInt() ?? 0,
        dayIndex: (j['day_index'] as num?)?.toInt() ?? 0,
        title: j['title'] as String? ?? 'Day',
        exercises: [
          for (final e in (j['exercises'] as List? ?? const []))
            if (e is Map)
              ProgramExercise.fromJson(Map<String, dynamic>.from(e)),
        ],
      );
}

/// `GET /v1/programs/:id` — a template plus its ordered day tree.
class ProgramDetail {
  const ProgramDetail({required this.template, required this.days});

  final ProgramTemplate template;
  final List<ProgramDay> days;

  factory ProgramDetail.fromJson(Map<String, dynamic> j) => ProgramDetail(
        template: ProgramTemplate.fromJson(j),
        days: [
          for (final d in (j['days'] as List? ?? const []))
            if (d is Map) ProgramDay.fromJson(Map<String, dynamic>.from(d)),
        ],
      );
}

/// An enrollment row (`ProgramEnrollment`). Created client-side-id: the
/// `enroll` body `{id}` is the NEW enrollment's id, not the template's.
class ProgramEnrollment {
  const ProgramEnrollment({
    required this.id,
    required this.templateId,
    this.planId,
    required this.status,
    required this.startedOn,
    required this.version,
  });

  final String id;
  final String templateId;

  /// The real `plans` row the enrollment created — null only for legacy rows.
  final String? planId;

  /// `active` | `completed` | `dropped`.
  final String status;

  /// `YYYY-MM-DD`.
  final String startedOn;
  final int version;

  bool get isActive => status == EnrollmentStatus.active;

  factory ProgramEnrollment.fromJson(Map<String, dynamic> j) =>
      ProgramEnrollment(
        id: j['id'] as String? ?? '',
        templateId: j['template_id'] as String? ?? '',
        planId: j['plan_id'] as String?,
        status: j['status'] as String? ?? EnrollmentStatus.active,
        startedOn: j['started_on'] as String? ?? '',
        version: (j['version'] as num?)?.toInt() ?? 0,
      );
}

/// Typed access for the Programs screens. Throws [ApiError] on non-2xx —
/// callers check [ApiError.status] 409 and [ApiError.conflictCurrent] for
/// already-enrolled / stale-version reconciliation.
class ProgramsService {
  ProgramsService(this._api);

  final RepSenseApi _api;

  /// `GET /v1/programs` — published templates only (RLS hides drafts).
  Future<List<ProgramTemplate>> fetchPrograms() async {
    final body = await _api.getJson('/v1/programs');
    final data = body['data'];
    return [
      for (final t in (data as List? ?? const []))
        if (t is Map) ProgramTemplate.fromJson(Map<String, dynamic>.from(t)),
    ];
  }

  /// `GET /v1/programs/:id` — template + ordered day tree. 404s for unknown
  /// or unpublished ids.
  Future<ProgramDetail> fetchProgram(String templateId) async {
    final body = await _api.getJson('/v1/programs/$templateId');
    final data = body['data'];
    final j = data is Map
        ? Map<String, dynamic>.from(data)
        : const <String, dynamic>{};
    return ProgramDetail.fromJson(j);
  }

  /// `POST /v1/programs/:id/enroll` `{id: <fresh uuid>}` — the body id is the
  /// enrollment's client-generated id (ProgramEnroll contract), deduped
  /// server-side by Idempotency-Key. Throws [ApiError] 409 'Already enrolled
  /// in this program' with the active enrollment on `conflictCurrent`.
  Future<ProgramEnrollment> enroll(String templateId) async {
    final body = await _api
        .postJson('/v1/programs/$templateId/enroll', {'id': newUuid()});
    final data = body['data'];
    final j = data is Map
        ? Map<String, dynamic>.from(data)
        : const <String, dynamic>{};
    return ProgramEnrollment.fromJson(j);
  }

  /// `POST /v1/programs/enrollments/:id/complete` with
  /// `If-Match: "<enrollment.version>"`. Throws [ApiError] 409 on a stale
  /// version or non-active enrollment (`conflictCurrent` carries the row).
  Future<ProgramEnrollment> complete(ProgramEnrollment enrollment) =>
      _transition(enrollment, 'complete');

  /// `POST /v1/programs/enrollments/:id/drop` — same optimistic lock as
  /// [complete].
  Future<ProgramEnrollment> drop(ProgramEnrollment enrollment) =>
      _transition(enrollment, 'drop');

  Future<ProgramEnrollment> _transition(
      ProgramEnrollment enrollment, String action) async {
    final body = await _api.postJson(
      '/v1/programs/enrollments/${enrollment.id}/$action',
      const <String, dynamic>{},
      headers: {'If-Match': '"${enrollment.version}"'},
    );
    final data = body['data'];
    final j = data is Map
        ? Map<String, dynamic>.from(data)
        : const <String, dynamic>{};
    return ProgramEnrollment.fromJson(j);
  }
}
