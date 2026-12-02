import 'dart:io';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/update_model.dart';
import '../services/update_service.dart';
import 'tv_focusable_card.dart';

class UpdateDialog extends StatefulWidget {
  final UpdateInfo updateInfo;

  const UpdateDialog({super.key, required this.updateInfo});

  static bool _isShowing = false;
  static String? _skippedVersionInSession;

  static Future<void> show(
    BuildContext context,
    UpdateInfo info, {
    bool isManual = false,
  }) async {
    if (_isShowing) return;
    if (!isManual && _skippedVersionInSession == info.latestVersion) {
      return;
    }

    _isShowing = true;
    try {
      await showDialog(
        context: context,
        barrierDismissible: true,
        builder: (ctx) => UpdateDialog(updateInfo: info),
      );
    } finally {
      _isShowing = false;
    }
  }

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  bool _isDownloading = false;
  bool _isDismissed = false;
  double _progress = 0.0;
  String _progressText = '';
  String? _errorMessage;
  int _lastProgressUiMs = 0;
  int _lastProgressPct = -1;

  @override
  void dispose() {
    if (_isDownloading && !_isDismissed) {
      UpdateService.cancelActiveDownload();
    }
    super.dispose();
  }

  void _dismissDialog({bool markSkipped = true}) {
    if (_isDismissed) return;
    _isDismissed = true;
    if (markSkipped) {
      UpdateDialog._skippedVersionInSession = widget.updateInfo.latestVersion;
    }
    if (_isDownloading) {
      UpdateService.cancelActiveDownload();
    }
    if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _startUpdate() async {
    if (_isDownloading) return;

    _lastProgressUiMs = 0;
    _lastProgressPct = -1;
    setState(() {
      _isDownloading = true;
      _errorMessage = null;
      _progress = 0.0;
      _progressText = 'Đang chuẩn bị tải...';
    });

    if (Platform.isAndroid) {
      final success = await UpdateService.downloadAndInstallApk(
        downloadUrl: widget.updateInfo.apkUrl,
        onProgress: (progress, received, total) {
          if (!mounted || _isDismissed) return;
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          final pct = total > 0 ? (progress * 100).toInt() : -1;
          if (pct != 100 && (nowMs - _lastProgressUiMs) < 120 && pct == _lastProgressPct) {
            return;
          }
          _lastProgressUiMs = nowMs;
          _lastProgressPct = pct;
          setState(() {
            _progress = total > 0 ? progress : 0.0;
            final recMB = (received / 1024 / 1024).toStringAsFixed(1);
            if (total > 0) {
              final totalMB = (total / 1024 / 1024).toStringAsFixed(1);
              _progressText = '$pct% ($recMB MB / $totalMB MB)';
            } else {
              _progressText = 'Đã tải $recMB MB...';
            }
          });
        },
      );

      if (_isDismissed || !mounted) return;

      if (success) {
        _dismissDialog(markSkipped: false);
      } else {
        setState(() {
          _isDownloading = false;
          _errorMessage = UpdateService.lastInstallError ??
              'Không thể mở file cài đặt. Bạn có thể thử lại hoặc bấm Bỏ qua.';
        });
      }
    } else if (Platform.isIOS) {
      // iOS with TrollStore 1-click (apple-magnifier://) or Safari fallback
      final success = await UpdateService.installIpaTrollStore(widget.updateInfo.ipaUrl);
      if (mounted && !_isDismissed) {
        if (success) {
          _dismissDialog(markSkipped: false);
        } else {
          setState(() {
            _isDownloading = false;
            _errorMessage = 'Không thể mở TrollStore hoặc trình duyệt Safari. Vui lòng truy cập https://stremio.laboon.vn/download để tải thủ công.';
          });
        }
      }
    } else {
      // macOS / Desktop platforms
      final targetUrl = widget.updateInfo.macosUrl.isNotEmpty
          ? widget.updateInfo.macosUrl
          : (widget.updateInfo.releaseUrl.isNotEmpty
              ? widget.updateInfo.releaseUrl
              : 'https://stremio.laboon.vn/download');
      final uri = Uri.parse(targetUrl);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      if (mounted && !_isDismissed) {
        _dismissDialog(markSkipped: false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.updateInfo;

    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) {
        if (didPop) return;
        _dismissDialog();
      },
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: Center(
          child: Container(
            width: 520,
            constraints: const BoxConstraints(maxHeight: 560),
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFF0284C7), width: 1.5),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF0284C7).withOpacity(0.25),
                  blurRadius: 10,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFF0284C7), Color(0xFF38BDF8)],
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.system_update_rounded, color: Colors.white, size: 28),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'CẬP NHẬT ỨNG DỤNG',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 0.5,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              Text(
                                'v${info.currentVersion}',
                                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                              ),
                              const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 6),
                                child: Icon(Icons.arrow_forward_rounded, color: Color(0xFF38BDF8), size: 14),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0284C7).withOpacity(0.2),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: const Color(0xFF38BDF8), width: 0.8),
                                ),
                                child: Text(
                                  'v${info.latestVersion}',
                                  style: const TextStyle(
                                    color: Color(0xFF38BDF8),
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    // Top-right Close / Skip button
                    TvFocusableCard(
                      onTap: _dismissDialog,
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E293B),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white12),
                        ),
                        child: const Icon(Icons.close_rounded, color: Color(0xFF94A3B8), size: 18),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 18),
                const Text(
                  'Nội dung cập nhật:',
                  style: TextStyle(color: Color(0xFFCBD5E1), fontSize: 13, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),

                // Changelog Box
                Flexible(
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF334155)),
                    ),
                    child: SingleChildScrollView(
                      child: Text(
                        info.changelog,
                        style: const TextStyle(
                          color: Color(0xFFE2E8F0),
                          fontSize: 13,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ),
                ),

                // Download Progress Bar (When downloading)
                if (_isDownloading) ...[
                  const SizedBox(height: 18),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Đang tải bản cập nhật...',
                            style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500),
                          ),
                          Text(
                            _progressText,
                            style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: _progress > 0 ? _progress : null,
                          minHeight: 8,
                          backgroundColor: const Color(0xFF1E293B),
                          valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF38BDF8)),
                        ),
                      ),
                    ],
                  ),
                ],

                // Error Notice
                if (_errorMessage != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _errorMessage!,
                    style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                  ),
                ],

                const SizedBox(height: 22),

                // Action Buttons (D-Pad remote friendly - Nút Bỏ qua luôn hiển thị để đóng bảng bất cứ lúc nào)
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TvFocusableCard(
                      onTap: _dismissDialog,
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1E293B),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF334155)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.close_rounded, color: Color(0xFFCBD5E1), size: 16),
                            const SizedBox(width: 6),
                            Text(
                              _isDownloading ? 'Hủy & Bỏ qua' : 'Bỏ qua',
                              style: const TextStyle(
                                color: Color(0xFFE2E8F0),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    TvFocusableCard(
                      onTap: _isDownloading ? () {} : _startUpdate,
                      autoFocus: true,
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                        decoration: BoxDecoration(
                          gradient: _isDownloading
                              ? const LinearGradient(colors: [Color(0xFF334155), Color(0xFF475569)])
                              : const LinearGradient(colors: [Color(0xFF0284C7), Color(0xFF38BDF8)]),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _isDownloading ? Icons.hourglass_top_rounded : Icons.download_rounded,
                              color: Colors.white,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              _isDownloading
                                  ? 'Đang cập nhật...'
                                  : Platform.isIOS
                                      ? 'Cài qua TrollStore'
                                      : Platform.isAndroid
                                          ? 'Cập nhật ngay'
                                          : 'Tải bản mới',
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
