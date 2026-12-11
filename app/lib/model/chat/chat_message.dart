import 'package:collection/collection.dart';

enum ChatDirection {
  sent('sent'),
  received('received')
  ;

  final String wireValue;

  const ChatDirection(this.wireValue);

  static ChatDirection fromWire(String? value) {
    return ChatDirection.values.firstWhereOrNull((e) => e.wireValue == value || e.name == value) ?? ChatDirection.sent;
  }
}

enum ChatMessageType {
  text('text'),
  image('image'),
  imageGroup('image_group'),
  file('file'),
  link('link')
  ;

  final String wireValue;

  const ChatMessageType(this.wireValue);

  static ChatMessageType fromWire(String? value) {
    return ChatMessageType.values.firstWhereOrNull((e) => e.wireValue == value || e.name == value) ?? ChatMessageType.text;
  }
}

enum ChatMessageStatus {
  pendingOffline('pending_offline'),
  sending('sending'),
  success('success'),
  failed('failed')
  ;

  final String wireValue;

  const ChatMessageStatus(this.wireValue);

  static ChatMessageStatus fromWire(String? value) {
    return ChatMessageStatus.values.firstWhereOrNull((e) => e.wireValue == value || e.name == value) ?? ChatMessageStatus.success;
  }
}

/// Cached OpenGraph / webpage preview metadata for link messages.
class ChatLinkMeta {
  final String url;
  final String? title;
  final String? description;
  final String? faviconUrl;
  final String? coverImageUrl;
  final String? siteName;
  final DateTime? fetchedAt;
  final bool failed;

  const ChatLinkMeta({
    required this.url,
    this.title,
    this.description,
    this.faviconUrl,
    this.coverImageUrl,
    this.siteName,
    this.fetchedAt,
    this.failed = false,
  });

  bool get hasRichPreview => (title != null && title!.trim().isNotEmpty) || (coverImageUrl != null && coverImageUrl!.trim().isNotEmpty);

  ChatLinkMeta copyWith({
    String? url,
    String? title,
    String? description,
    String? faviconUrl,
    String? coverImageUrl,
    String? siteName,
    DateTime? fetchedAt,
    bool? failed,
  }) {
    return ChatLinkMeta(
      url: url ?? this.url,
      title: title ?? this.title,
      description: description ?? this.description,
      faviconUrl: faviconUrl ?? this.faviconUrl,
      coverImageUrl: coverImageUrl ?? this.coverImageUrl,
      siteName: siteName ?? this.siteName,
      fetchedAt: fetchedAt ?? this.fetchedAt,
      failed: failed ?? this.failed,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'url': url,
      if (title != null) 'title': title,
      if (description != null) 'description': description,
      if (faviconUrl != null) 'faviconUrl': faviconUrl,
      if (coverImageUrl != null) 'coverImageUrl': coverImageUrl,
      if (siteName != null) 'siteName': siteName,
      if (fetchedAt != null) 'fetchedAt': fetchedAt!.toUtc().toIso8601String(),
      'failed': failed,
    };
  }

  factory ChatLinkMeta.fromJson(Map<String, dynamic> json) {
    final fetchedRaw = json['fetchedAt'];
    return ChatLinkMeta(
      url: json['url'] as String? ?? '',
      title: json['title'] as String?,
      description: json['description'] as String?,
      faviconUrl: json['faviconUrl'] as String?,
      coverImageUrl: json['coverImageUrl'] as String?,
      siteName: json['siteName'] as String?,
      fetchedAt: fetchedRaw is String ? DateTime.tryParse(fetchedRaw)?.toUtc() : null,
      failed: json['failed'] == true,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ChatLinkMeta &&
        other.url == url &&
        other.title == title &&
        other.description == description &&
        other.faviconUrl == faviconUrl &&
        other.coverImageUrl == coverImageUrl &&
        other.siteName == siteName &&
        other.fetchedAt == fetchedAt &&
        other.failed == failed;
  }

  @override
  int get hashCode => Object.hash(url, title, description, faviconUrl, coverImageUrl, siteName, fetchedAt, failed);
}

/// Persistent chat / transfer record grouped by [peerFingerprint].
///
/// Only stores local absolute paths for files/images — never copies source files.
class ChatMessage {
  final String id;
  final String peerFingerprint;
  final ChatDirection direction;
  final ChatMessageType type;

  /// For [ChatMessageType.text] / [ChatMessageType.link]: single-element list containing text or URL.
  /// For [ChatMessageType.image] / [ChatMessageType.file]: single-element list containing local absolute path.
  /// For [ChatMessageType.imageGroup]: list of local absolute file paths.
  final List<String> content;

  final String? fileName;
  final int? fileSize;
  final DateTime timestamp;
  final ChatMessageStatus status;
  final bool isPinned;
  final bool isFavorite;
  final ChatLinkMeta? linkMeta;

  const ChatMessage({
    required this.id,
    required this.peerFingerprint,
    required this.direction,
    required this.type,
    required this.content,
    this.fileName,
    this.fileSize,
    required this.timestamp,
    required this.status,
    this.isPinned = false,
    this.isFavorite = false,
    this.linkMeta,
  });

  bool get isSent => direction == ChatDirection.sent;
  bool get isReceived => direction == ChatDirection.received;
  bool get isFileBased => type == ChatMessageType.image || type == ChatMessageType.imageGroup || type == ChatMessageType.file;

  /// Convenience text/URL accessor for text and link messages.
  String get textContent => content.isEmpty ? '' : content.first;

  /// Convenience absolute file path list for image/file messages.
  List<String> get filePaths => isFileBased ? content : const [];

  /// Primary local path for single-file or single-image messages.
  String? get primaryPath => isFileBased && content.isNotEmpty ? content.first : null;

  ChatMessage copyWith({
    String? id,
    String? peerFingerprint,
    ChatDirection? direction,
    ChatMessageType? type,
    List<String>? content,
    String? fileName,
    bool clearFileName = false,
    int? fileSize,
    bool clearFileSize = false,
    DateTime? timestamp,
    ChatMessageStatus? status,
    bool? isPinned,
    bool? isFavorite,
    ChatLinkMeta? linkMeta,
    bool clearLinkMeta = false,
  }) {
    return ChatMessage(
      id: id ?? this.id,
      peerFingerprint: peerFingerprint ?? this.peerFingerprint,
      direction: direction ?? this.direction,
      type: type ?? this.type,
      content: content ?? this.content,
      fileName: clearFileName ? null : (fileName ?? this.fileName),
      fileSize: clearFileSize ? null : (fileSize ?? this.fileSize),
      timestamp: timestamp ?? this.timestamp,
      status: status ?? this.status,
      isPinned: isPinned ?? this.isPinned,
      isFavorite: isFavorite ?? this.isFavorite,
      linkMeta: clearLinkMeta ? null : (linkMeta ?? this.linkMeta),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'peerFingerprint': peerFingerprint,
      'direction': direction.wireValue,
      'type': type.wireValue,
      'content': content,
      if (fileName != null) 'fileName': fileName,
      if (fileSize != null) 'fileSize': fileSize,
      'timestamp': timestamp.toUtc().toIso8601String(),
      'status': status.wireValue,
      'isPinned': isPinned,
      'isFavorite': isFavorite,
      if (linkMeta != null) 'linkMeta': linkMeta!.toJson(),
    };
  }

  factory ChatMessage.fromJson(Map<String, dynamic> json) {
    final rawContent = json['content'];
    final List<String> parsedContent;
    if (rawContent is List) {
      parsedContent = rawContent.map((e) => e.toString()).toList();
    } else if (rawContent is String) {
      parsedContent = [rawContent];
    } else {
      parsedContent = const [];
    }

    final rawTimestamp = json['timestamp'];
    DateTime parsedTimestamp;
    if (rawTimestamp is String) {
      parsedTimestamp = DateTime.tryParse(rawTimestamp)?.toUtc() ?? DateTime.now().toUtc();
    } else if (rawTimestamp is int) {
      parsedTimestamp = DateTime.fromMillisecondsSinceEpoch(rawTimestamp, isUtc: true);
    } else {
      parsedTimestamp = DateTime.now().toUtc();
    }

    final rawLinkMeta = json['linkMeta'];
    final ChatLinkMeta? parsedLinkMeta = rawLinkMeta is Map<String, dynamic>
        ? ChatLinkMeta.fromJson(rawLinkMeta)
        : (rawLinkMeta is Map ? ChatLinkMeta.fromJson(Map<String, dynamic>.from(rawLinkMeta)) : null);

    return ChatMessage(
      id: json['id'] as String? ?? '',
      peerFingerprint: json['peerFingerprint'] as String? ?? '',
      direction: ChatDirection.fromWire(json['direction'] as String?),
      type: ChatMessageType.fromWire(json['type'] as String?),
      content: List<String>.unmodifiable(parsedContent),
      fileName: json['fileName'] as String?,
      fileSize: (json['fileSize'] as num?)?.toInt(),
      timestamp: parsedTimestamp,
      status: ChatMessageStatus.fromWire(json['status'] as String?),
      isPinned: json['isPinned'] == true,
      isFavorite: json['isFavorite'] == true,
      linkMeta: parsedLinkMeta,
    );
  }

  static const _listEq = ListEquality<String>();

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ChatMessage &&
        other.id == id &&
        other.peerFingerprint == peerFingerprint &&
        other.direction == direction &&
        other.type == type &&
        _listEq.equals(other.content, content) &&
        other.fileName == fileName &&
        other.fileSize == fileSize &&
        other.timestamp == timestamp &&
        other.status == status &&
        other.isPinned == isPinned &&
        other.isFavorite == isFavorite &&
        other.linkMeta == linkMeta;
  }

  @override
  int get hashCode => Object.hash(
    id,
    peerFingerprint,
    direction,
    type,
    _listEq.hash(content),
    fileName,
    fileSize,
    timestamp,
    status,
    isPinned,
    isFavorite,
    linkMeta,
  );
}
