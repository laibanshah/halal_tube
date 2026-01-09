import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:flutter_downloader/flutter_downloader.dart';
import 'package:permission_handler/permission_handler.dart';
import 'youtube_utils.dart'; // Imports our logic file

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  // Initialize Downloader (Requires SQLite on Android)
  await FlutterDownloader.initialize(debug: true, ignoreSsl: true);

  runApp(const HalalTubeApp());
}

class HalalTubeApp extends StatelessWidget {
  const HalalTubeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Halal Tube',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF0F9D58), // Halal Green
          brightness: Brightness.dark,
        ),
      ),
      home: const VideoScreen(),
    );
  }
}

class VideoScreen extends StatefulWidget {
  const VideoScreen({super.key});

  @override
  State<VideoScreen> createState() => _VideoScreenState();
}

class _VideoScreenState extends State<VideoScreen> {
  // Services
  final YouTubeService _ytService = YouTubeService();
  final DownloadService _dlService = DownloadService();

  // Player
  late final Player player = Player();
  late final VideoController controller = VideoController(player);

  // State
  VideoStreamInfoWrapper? _info;
  bool _loading = false;
  String _status = "Waiting for Share...";
  final TextEditingController _urlController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _checkPermissions();
    _handleIncomingShares();
  }

  // Check Android 13+ Permissions
  Future<void> _checkPermissions() async {
    await [
      Permission.storage,
      Permission.notification,
      Permission.manageExternalStorage
    ].request();
  }

  void _handleIncomingShares() {
    // 1. Initial Share (App was closed)
    _ytService.getInitialSharedUrl().then((url) {
      if (url != null) _loadVideo(url);
    });

    // 2. New Share (App is in memory)
    _ytService.getSharedUrlStream().listen((url) {
      if (url != null) _loadVideo(url);
    });
  }

  Future<void> _loadVideo(String url) async {
    setState(() { _loading = true; _status = "Fetching Info..."; _urlController.text = url; });
    try {
      final data = await _ytService.getManifest(url);
      setState(() { _info = data; _loading = false; _status = "Ready"; });
      // Auto-play the streamable muxed version
      await player.open(Media(data.muxedUrl));
    } catch (e) {
      setState(() { _loading = false; _status = "Error: $e"; });
    }
  }

  void _downloadMedia({required bool audioOnly}) {
    if (_info == null) return;
    _dlService.downloadMedia(
        videoUrl: _info!.highResVideoUrl,
        audioUrl: _info!.audioUrl,
        fileName: _info!.videoTitle,
        onStatus: (msg) => setState(() => _status = msg),
        audioOnly: audioOnly
    );
  }

  @override
  void dispose() {
    player.dispose();
    _ytService.dispose();
    _urlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Image.asset('assets/icons/app_icon.png', height: 32, errorBuilder: (_,__,___)=>const Icon(Icons.play_circle)),
            const SizedBox(width: 10),
            const Text("Halal Tube"),
          ],
        ),
      ),
      body: Column(
        children: [
          // Player
          AspectRatio(
            aspectRatio: 16/9,
            child: Container(
              color: Colors.black,
              child: Video(controller: controller),
            ),
          ),

          // Controls
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_info != null) ...[
                    Text(_info!.videoTitle, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    Text(_info!.author, style: TextStyle(color: Colors.grey[400])),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () => _downloadMedia(audioOnly: false),
                            icon: const Icon(Icons.video_file),
                            label: Text("Video (${_info!.qualityLabel})"),
                            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () => _downloadMedia(audioOnly: true),
                            icon: const Icon(Icons.music_note),
                            label: const Text("Audio (MP3)"),
                          ),
                        ),
                      ],
                    ),
                  ] else ...[
                    TextField(
                      controller: _urlController,
                      decoration: InputDecoration(
                        labelText: "Paste YouTube URL",
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.arrow_forward),
                          onPressed: () => _loadVideo(_urlController.text),
                        ),
                      ),
                    ),
                  ],
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: Colors.grey[900], borderRadius: BorderRadius.circular(8)),
                    child: Text("Status: $_status", style: const TextStyle(fontFamily: 'monospace')),
                  )
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}