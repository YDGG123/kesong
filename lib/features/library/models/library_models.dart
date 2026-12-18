import 'package:flutter/foundation.dart';

import '../../player/models/track.dart';

@immutable
class LibraryState {
  const LibraryState({this.recents = const <Track>[], this.ready = false});

  final List<Track> recents;
  final bool ready;

  LibraryState copyWith({List<Track>? recents, bool? ready}) {
    return LibraryState(
      recents: recents ?? this.recents,
      ready: ready ?? this.ready,
    );
  }
}
