// Plain data classes shared by the app, the mock server and the upload queue.

enum SevaStatus { requested, assigned, completed }

extension SevaStatusText on SevaStatus {
  String get label => switch (this) {
        SevaStatus.requested => 'Looking for a Sevak',
        SevaStatus.assigned => 'Sevak assigned',
        SevaStatus.completed => 'Seva completed',
      };
}

class SevaRequest {
  final String id;
  final String familyName;
  final String sevaType;
  final String place;
  final DateTime date;
  final String notes;
  final SevaStatus status;
  final String? sevakName;

  const SevaRequest({
    required this.id,
    required this.familyName,
    required this.sevaType,
    required this.place,
    required this.date,
    required this.notes,
    required this.status,
    this.sevakName,
  });

  SevaRequest copyWith({SevaStatus? status, String? sevakName}) => SevaRequest(
        id: id,
        familyName: familyName,
        sevaType: sevaType,
        place: place,
        date: date,
        notes: notes,
        status: status ?? this.status,
        sevakName: sevakName ?? this.sevakName,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'familyName': familyName,
        'sevaType': sevaType,
        'place': place,
        'date': date.toIso8601String(),
        'notes': notes,
        'status': status.name,
        'sevakName': sevakName,
      };

  factory SevaRequest.fromJson(Map<String, dynamic> j) => SevaRequest(
        id: j['id'] as String,
        familyName: j['familyName'] as String,
        sevaType: j['sevaType'] as String,
        place: j['place'] as String,
        date: DateTime.parse(j['date'] as String),
        notes: j['notes'] as String? ?? '',
        status: SevaStatus.values.byName(j['status'] as String),
        sevakName: j['sevakName'] as String?,
      );
}

/// An update as the server (and so the family) sees it.
class ServerUpdate {
  final String id;
  final String requestId;
  final String text;

  /// Server path such as /updates/<id>/photo, or null when there is no photo.
  final String? photoPath;
  final DateTime createdAt;
  final bool seenByFamily;

  const ServerUpdate({
    required this.id,
    required this.requestId,
    required this.text,
    required this.photoPath,
    required this.createdAt,
    required this.seenByFamily,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'requestId': requestId,
        'text': text,
        'photoPath': photoPath,
        'createdAt': createdAt.toIso8601String(),
        'seenByFamily': seenByFamily,
      };

  factory ServerUpdate.fromJson(Map<String, dynamic> j) => ServerUpdate(
        id: j['id'] as String,
        requestId: j['requestId'] as String,
        text: j['text'] as String? ?? '',
        photoPath: j['photoPath'] as String?,
        createdAt: DateTime.parse(j['createdAt'] as String),
        seenByFamily: j['seenByFamily'] as bool? ?? false,
      );
}

/// Where a Sevak's update is on its way to the family.
enum OutboxStatus {
  /// Written to the phone's storage; not yet tried.
  savedOnDevice,

  /// A request is in flight right now.
  sending,

  /// Last try failed for a temporary reason; will retry by itself.
  waiting,

  /// Will not retry by itself. The Sevak must act (retry or re-attach photo).
  needsAttention,

  /// Server confirmed it has the update.
  sent,

  /// The family has opened it.
  delivered,
}

/// One Sevak update sitting in the on-device outbox.
/// [id] doubles as the idempotency key: retries never create duplicates.
class OutboxItem {
  final String id;
  final String requestId;
  final String text;
  final String? photoPath;
  final DateTime createdAt;
  final OutboxStatus status;
  final int attempts;
  final DateTime? nextAttemptAt;
  final String? lastError;
  final String? serverId;

  const OutboxItem({
    required this.id,
    required this.requestId,
    required this.text,
    required this.createdAt,
    this.photoPath,
    this.status = OutboxStatus.savedOnDevice,
    this.attempts = 0,
    this.nextAttemptAt,
    this.lastError,
    this.serverId,
  });

  bool get isFinished =>
      status == OutboxStatus.sent || status == OutboxStatus.delivered;

  OutboxItem copyWith({
    OutboxStatus? status,
    int? attempts,
    DateTime? nextAttemptAt,
    bool clearNextAttempt = false,
    String? lastError,
    bool clearError = false,
    String? serverId,
  }) =>
      OutboxItem(
        id: id,
        requestId: requestId,
        text: text,
        photoPath: photoPath,
        createdAt: createdAt,
        status: status ?? this.status,
        attempts: attempts ?? this.attempts,
        nextAttemptAt:
            clearNextAttempt ? null : (nextAttemptAt ?? this.nextAttemptAt),
        lastError: clearError ? null : (lastError ?? this.lastError),
        serverId: serverId ?? this.serverId,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'requestId': requestId,
        'text': text,
        'photoPath': photoPath,
        'createdAt': createdAt.toIso8601String(),
        'status': status.name,
        'attempts': attempts,
        'nextAttemptAt': nextAttemptAt?.toIso8601String(),
        'lastError': lastError,
        'serverId': serverId,
      };

  factory OutboxItem.fromJson(Map<String, dynamic> j) => OutboxItem(
        id: j['id'] as String,
        requestId: j['requestId'] as String,
        text: j['text'] as String,
        photoPath: j['photoPath'] as String?,
        createdAt: DateTime.parse(j['createdAt'] as String),
        status: OutboxStatus.values.byName(j['status'] as String),
        attempts: j['attempts'] as int? ?? 0,
        nextAttemptAt: j['nextAttemptAt'] == null
            ? null
            : DateTime.parse(j['nextAttemptAt'] as String),
        lastError: j['lastError'] as String?,
        serverId: j['serverId'] as String?,
      );
}
