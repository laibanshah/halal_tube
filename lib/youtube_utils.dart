import 'dart:io';
import 'dart:async';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter_downloader/flutter_downloader.dart';
import 'package:path/path.dart' as path;

// --- DATA MODELS ---
class VideoStreamInfoWrapper {
  final String videoTitle;
  final String author;
  final String thumbUrl;
  final String muxedUrl; // 720p with audio (ready to play)
  final String highResVideoUrl; // 1080p+ (video only)
  final String audioUrl; // Audio only
  final String qualityLabel;
  final Duration duration;

  VideoStreamInfoWrapper({
    required this.videoTitle,
    required this.author,
    required this.thumbUrl,
    required this.muxedUrl,
    required this.highResVideoUrl,
    required this.audioUrl,
    required this.qualityLabel,
    required this.duration,
  });
}

// --- YOUTUBE SERVICE ---
class YouTubeService {
  final YoutubeExplode _yt = YoutubeExplode();

  Stream<String?> getSharedUrlStream() {
    return ReceiveSharingIntent.instance.getMediaStream().map((event) {
      if (event.isNotEmpty) return event.first.path;
      return null;
    });
  }

  Future<String?> getInitialSharedUrl() async {
    final shared = await ReceiveSharingIntent.instance.getInitialMedia();
    if (shared.isNotEmpty) return shared.first.path;
    return null;
  }

  Future<VideoStreamInfoWrapper> getManifest(String url) async {
    VideoId videoId = VideoId(url);
    var video = await _yt.videos.get(videoId);
    var manifest = await _yt.videos.streamsClient.getManifest(videoId);

    // Get Best Streams
    var muxed = manifest.muxed.withHighestBitrate();
    var videoOnly = manifest.videoOnly.sortByVideoQuality().first;
    var audioOnly = manifest.audioOnly.withHighestBitrate();

    return VideoStreamInfoWrapper(
      videoTitle: video.title,
      author: video.author,
      thumbUrl: video.thumbnails.highResUrl,
      muxedUrl: muxed.url.toString(),
      highResVideoUrl: videoOnly.url.toString(),
      audioUrl: audioOnly.url.toString(),
      qualityLabel: videoOnly.videoQuality.toString(),
      duration: video.duration ?? Duration.zero,
    );
  }

  void dispose() {
    _yt.close();
  }
}

// --- FFMPEG & DOWNLOAD SERVICE ---
class DownloadService {

  /// Downloads video and audio then merges them.
  /// If [audioOnly] is true, only downloads audio and converts to MP3.
  Future<void> downloadMedia({
    required String videoUrl,
    required String audioUrl,
    required String fileName,
    required Function(String) onStatus,
    bool audioOnly = false,
  }) async {

    // 1. Prepare Paths
    final Directory? appDir = await getExternalStorageDirectory();
    // Usually /storage/emulated/0/Android/data/com.example.halal_tube/files
    final String basePath = appDir!.path;

    final cleanName = fileName.replaceAll(RegExp(r'[^\w\s]+'), '').trim();
    final String videoFile = "temp_v_$cleanName.mp4";
    final String audioFile = "temp_a_$cleanName.m4a"; 
    // If audioOnly, final is .mp3, else .mp4
    final String finalExtension = audioOnly ? ".mp3" : ".mp4";
    final String finalFile = "$cleanName$finalExtension";

    // Check if file already exists
    if (await File(path.join(basePath, finalFile)).exists()) {
      onStatus("File already exists: $finalFile");
      return; 
    }

    onStatus("Queueing Downloads...");

    String? vTaskId;
    
    // Only download video if NOT audio only
    if (!audioOnly) {
       vTaskId = await FlutterDownloader.enqueue(
        url: videoUrl,
        savedDir: basePath,
        fileName: videoFile,
        showNotification: true,
        openFileFromNotification: false,
      );
    }

    final aTaskId = await FlutterDownloader.enqueue(
      url: audioUrl,
      savedDir: basePath,
      fileName: audioFile,
      showNotification: true, // Show progress in notification
      openFileFromNotification: false,
    );

    // 3. Wait for Downloads to Finish
    // In a real app we would use Port, but polling is safer for this 'script' style without complex lifecycle mgmt
    bool downloading = true;
    onStatus("Downloading...");

    while (downloading) {
      await Future.delayed(const Duration(seconds: 1));

      // Build query
      String query = "SELECT * FROM task WHERE task_id = '$aTaskId'";
      if (vTaskId != null) query += " OR task_id = '$vTaskId'";
      
      final tasks = await FlutterDownloader.loadTasksWithRawQuery(query: query);

      if (tasks != null) {
        // Check if all tasks are done
        bool allComplete = true;
        bool anyFailed = false;

        for (var task in tasks) {
          if (task.status == DownloadTaskStatus.failed) anyFailed = true;
          if (task.status != DownloadTaskStatus.complete) allComplete = false;
        }

        if (anyFailed) {
          onStatus("Download Failed. Please try again.");
          return;
        }

        if (allComplete) {
          downloading = false;
        }
      }
    }

    // 4. Processing with FFmpeg
    onStatus("Processing...");

    String command;
    if (audioOnly) {
      // Convert m4a to mp3
      command = '-y -i "$basePath/$audioFile" -c:a libmp3lame -q:a 2 "$basePath/$finalFile"';
    } else {
      // Merge Video + Audio (copy streams)
      command = '-y -i "$basePath/$videoFile" -i "$basePath/$audioFile" -c:v copy -c:a copy "$basePath/$finalFile"';
    }

    await FFmpegKit.execute(command).then((session) async {
      final returnCode = await session.getReturnCode();

      if (ReturnCode.isSuccess(returnCode)) {
        onStatus("Saved to: $basePath/$finalFile");
        // Cleanup temps
        if (await File(path.join(basePath, videoFile)).exists()) {
          await File(path.join(basePath, videoFile)).delete();
        }
        if (await File(path.join(basePath, audioFile)).exists()) {
          await File(path.join(basePath, audioFile)).delete();
        }
      } else {
        onStatus("Processing Failed: ${await session.getLogsAsString()}");
      }
    });
  }
}