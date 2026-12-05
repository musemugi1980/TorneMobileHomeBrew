/// PIXELA live channel list (docs/pixela-support-design.md
/// section 5): the terrestrial channels of one registered
/// tuner, from its ContentDirectory. Tapping a channel starts
/// the measured live flow through the PIXELA playback engine
/// and hands the session to the shared player screen. No EPG
/// in this phase — the list is channel names only.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app/providers.dart';
import '../core/core.dart';
import 'error_messages.dart';
import 'playback_launcher.dart';
import 'player_screen.dart';
import 'widgets.dart';

class PixelaLiveScreen extends ConsumerStatefulWidget {
  const PixelaLiveScreen({super.key, required this.registration});

  final RegisteredPixela registration;

  @override
  ConsumerState<PixelaLiveScreen> createState() => _PixelaLiveScreenState();
}

class _PixelaLiveScreenState extends ConsumerState<PixelaLiveScreen> {
  late Future<List<LiveBand>> _bands;
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _bands = ref
        .read(pixelaLiveCatalogProvider(widget.registration))
        .listLiveChannels();
  }

  Future<void> _watch(LiveChannel channel) async {
    if (_starting) return;
    if (channel.res.isEmpty) {
      showSnack(context, '視聴可能なコンテンツがありません');
      return;
    }
    final engine = ref.read(pixelaPlaybackEngineProvider(widget.registration));
    final res = channel.res.first;
    setState(() => _starting = true);
    try {
      await startPlaybackAndShowPlayer(
        context: context,
        ref: ref,
        start: () => engine.startLivePlayback(channel, res),
        buildPlayer: (session) => PlayerScreen(
          title: channel.channelName ?? channel.programTitle,
          session: session,
          live: true,
          liveRestart: () => engine.startLivePlayback(channel, res),
        ),
        unsupportedSubject: 'TV視聴',
        startFailureMessage: '視聴を開始できませんでした',
      );
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('ライブ視聴'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '更新',
            onPressed: () => setState(_load),
          ),
        ],
      ),
      body: FutureBuilder<List<LiveBand>>(
        future: _bands,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            final e = snapshot.error;
            return ListView(
              children: [
                ListTile(
                  title: const Text('チャンネルを取得できませんでした'),
                  subtitle: Text(e is NasneError
                      ? errorDetailText(e)
                      : '$e'),
                ),
              ],
            );
          }
          final bands = snapshot.data ?? const [];
          final channels = [
            for (final band in bands) ...band.channels,
          ];
          if (channels.isEmpty) {
            return const Center(child: Text('チャンネルがありません'));
          }
          return ListView.builder(
            itemCount: channels.length,
            itemBuilder: (context, i) {
              final channel = channels[i];
              return ListTile(
                leading: const Icon(Icons.tv),
                title: Text(channel.channelName ?? channel.programTitle),
                trailing: _starting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.play_arrow),
                onTap: () => _watch(channel),
              );
            },
          );
        },
      ),
    );
  }
}
