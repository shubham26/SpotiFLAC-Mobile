import 'dart:async';
import 'package:cast/cast.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spotiflac_android/providers/playback_provider.dart';
import 'package:spotiflac_android/utils/logger.dart';

final _log = AppLogger('CastProvider');

class CastState {
  final List<CastDevice> devices;
  final CastDevice? selectedDevice;
  final CastSession? session;
  final bool isScanning;

  const CastState({
    this.devices = const [],
    this.selectedDevice,
    this.session,
    this.isScanning = false,
  });

  CastState copyWith({
    List<CastDevice>? devices,
    CastDevice? selectedDevice,
    bool clearSelectedDevice = false,
    CastSession? session,
    bool clearSession = false,
    bool? isScanning,
  }) {
    return CastState(
      devices: devices ?? this.devices,
      selectedDevice: clearSelectedDevice ? null : (selectedDevice ?? this.selectedDevice),
      session: clearSession ? null : (session ?? this.session),
      isScanning: isScanning ?? this.isScanning,
    );
  }
}

class CastController extends Notifier<CastState> {
  StreamSubscription<List<CastDevice>>? _discoverySubscription;
  String? _lastCastedUrl;

  @override
  CastState build() {
    ref.onDispose(() {
      _discoverySubscription?.cancel();
      state.session?.close();
    });

    // Listen to playback changes to auto-cast when track changes
    ref.listen(playbackProvider, (previous, next) {
      if (state.session != null && next.currentItem != null) {
        final url = next.currentItem!.sourceUri;
        if (url.isNotEmpty && url != _lastCastedUrl && next.currentItem?.isLocal != true) {
          castUrl(
            url,
            title: next.currentItem!.title,
            artist: next.currentItem!.artist,
            coverUrl: next.currentItem!.coverUrl,
          );
        }
      }
    });

    return const CastState();
  }

  void startDiscovery() {
    if (state.isScanning) return;

    state = state.copyWith(isScanning: true);
    _log.d('Starting Cast discovery');

    _discoverySubscription?.cancel();
    _discoverySubscription = CastDiscoveryService().search().listen(
      (devices) {
        state = state.copyWith(devices: devices);
      },
      onError: (e) {
        _log.e('Cast discovery error: $e');
        state = state.copyWith(isScanning: false);
      },
      onDone: () {
        state = state.copyWith(isScanning: false);
      },
    );
  }

  void stopDiscovery() {
    _discoverySubscription?.cancel();
    _discoverySubscription = null;
    state = state.copyWith(isScanning: false);
  }

  Future<void> connect(CastDevice device) async {
    _log.i('Connecting to Cast device: ${device.name}');
    stopDiscovery();

    try {
      final session = await CastSessionManager().startSession(device);

      state = state.copyWith(
        selectedDevice: device,
        session: session,
      );

      session.stateStream.listen((sessionState) {
        if (sessionState == CastSessionState.closed) {
          _log.i('Cast session closed');
          state = state.copyWith(clearSelectedDevice: true, clearSession: true);
          _lastCastedUrl = null;
        }
      });

      _log.i('Cast session started successfully');
    } catch (e) {
      _log.e('Failed to start Cast session: $e');
      state = state.copyWith(clearSelectedDevice: true, clearSession: true);
    }
  }

  Future<void> disconnect() async {
    await state.session?.close();
    state = state.copyWith(clearSelectedDevice: true, clearSession: true);
    _lastCastedUrl = null;
  }

  Future<void> castUrl(String url, {String? title, String? artist, String? coverUrl}) async {
    final session = state.session;
    if (session == null) {
      _log.w('Cannot cast URL: no active session');
      return;
    }

    if (url.isEmpty || url.startsWith('file://') || url.startsWith('content://') || url.contains('localhost')) {
      _log.w('Cannot cast local or empty URL: $url');
      return;
    }

    _log.i('Casting URL: $url');
    _lastCastedUrl = url;

    session.sendMessage(CastSession.kNamespaceMedia, {
      'type': 'LOAD',
      'autoPlay': true,
      'currentTime': 0,
      'media': {
        'contentId': url,
        'contentType': _inferContentType(url),
        'streamType': 'BUFFERED',
        'metadata': {
          'metadataType': 0,
          'title': title ?? '',
          'artist': artist ?? '',
          'images': [
            {'url': coverUrl ?? ''}
          ],
        },
      },
    });
  }

  String _inferContentType(String url) {
    if (url.contains('.flac')) return 'audio/flac';
    if (url.contains('.mp3')) return 'audio/mpeg';
    if (url.contains('.m4a')) return 'audio/mp4';
    if (url.contains('.opus')) return 'audio/ogg';
    return 'audio/mpeg';
  }
}

final castProvider = NotifierProvider<CastController, CastState>(
  CastController.new,
);
