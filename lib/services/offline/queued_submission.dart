class QueuedSubmission {
  final String type; // 'sos' | 'incident'
  final String idempotencyKey;
  final Map<String, dynamic> payload;
  final DateTime queuedAt;
  final int attempts;
  final String? lastError;

  const QueuedSubmission({
    required this.type,
    required this.idempotencyKey,
    required this.payload,
    required this.queuedAt,
    this.attempts = 0,
    this.lastError,
  });

  QueuedSubmission copyWith({int? attempts, String? lastError}) => QueuedSubmission(
        type: type,
        idempotencyKey: idempotencyKey,
        payload: payload,
        queuedAt: queuedAt,
        attempts: attempts ?? this.attempts,
        lastError: lastError,
      );

  Map<String, dynamic> toMap() => {
        'type': type,
        'idempotency_key': idempotencyKey,
        'payload': payload,
        'queued_at': queuedAt.toIso8601String(),
        'attempts': attempts,
        'last_error': lastError,
      };

  factory QueuedSubmission.fromMap(Map<String, dynamic> map) => QueuedSubmission(
        type: map['type'] as String? ?? 'incident',
        idempotencyKey: map['idempotency_key'] as String,
        payload: Map<String, dynamic>.from(map['payload'] as Map? ?? const {}),
        queuedAt: DateTime.tryParse(map['queued_at'] as String? ?? '') ?? DateTime.now().toUtc(),
        attempts: (map['attempts'] as num?)?.toInt() ?? 0,
        lastError: map['last_error'] as String?,
      );
}
