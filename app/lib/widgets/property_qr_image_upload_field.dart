import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../services/property_qr_upload_repository.dart';

typedef PropertyQrImagePicker = Future<XFile?> Function();

class PropertyQrImageUploadField extends StatefulWidget {
  const PropertyQrImageUploadField({
    required this.imageUrl,
    required this.onChanged,
    this.propertyId,
    this.repository,
    this.pickImage,
    this.onUploadingChanged,
    this.errorText,
    super.key,
  });

  final String? imageUrl;
  final String? propertyId;
  final ValueChanged<String?> onChanged;
  final PropertyQrUploadRepository? repository;
  final PropertyQrImagePicker? pickImage;
  final ValueChanged<bool>? onUploadingChanged;
  final String? errorText;

  @override
  State<PropertyQrImageUploadField> createState() =>
      _PropertyQrImageUploadFieldState();
}

class _PropertyQrImageUploadFieldState
    extends State<PropertyQrImageUploadField> {
  Uint8List? _selectedBytes;
  String? _selectedFormat;
  bool _isUploading = false;
  double? _progress;
  String? _uploadError;

  Future<void> _selectOrRetryUpload() async {
    if (_isUploading) return;
    try {
      if (_selectedBytes == null) {
        final picker =
            widget.pickImage ??
            () => ImagePicker().pickImage(source: ImageSource.gallery);
        final file = await picker();
        if (file == null) return;
        final bytes = await file.readAsBytes();
        if (!mounted) return;
        if (bytes.isEmpty || bytes.length > maxPropertyQrImageBytes) {
          setState(() {
            _uploadError = 'Choose an image no larger than 5 MB.';
            _selectedBytes = null;
            _selectedFormat = null;
          });
          return;
        }
        final format = propertyQrImageFormat(bytes);
        if (format == null) {
          setState(() {
            _uploadError = 'Choose a valid JPG, PNG, or WebP image.';
            _selectedBytes = null;
            _selectedFormat = null;
          });
          return;
        }
        setState(() {
          _selectedBytes = bytes;
          _selectedFormat = format;
          _uploadError = null;
        });
      }

      final bytes = _selectedBytes;
      final format = _selectedFormat;
      if (bytes == null || format == null) return;
      setState(() {
        _isUploading = true;
        _progress = 0;
        _uploadError = null;
      });
      widget.onUploadingChanged?.call(true);
      final url =
          await (widget.repository ?? FirebasePropertyQrUploadRepository())
              .upload(
                propertyId: widget.propertyId,
                bytes: bytes,
                format: format,
                onProgress: (sent, total) {
                  if (!mounted) return;
                  setState(() => _progress = total == 0 ? null : sent / total);
                },
              );
      if (!mounted) return;
      setState(() {
        _selectedBytes = null;
        _selectedFormat = null;
        _isUploading = false;
        _progress = null;
      });
      widget.onChanged(url);
      widget.onUploadingChanged?.call(false);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isUploading = false;
        _progress = null;
        _uploadError = 'Could not upload QR image: $error';
      });
      widget.onUploadingChanged?.call(false);
    }
  }

  void _removeImage() {
    if (_isUploading) return;
    setState(() {
      _selectedBytes = null;
      _selectedFormat = null;
      _uploadError = null;
      _progress = null;
    });
    widget.onChanged(null);
  }

  @override
  Widget build(BuildContext context) {
    final hasImage = _selectedBytes != null || widget.imageUrl != null;
    final buttonLabel = _selectedBytes != null && _uploadError != null
        ? 'Retry Upload'
        : widget.imageUrl == null
        ? 'Upload QR Image'
        : 'Replace QR Image';
    final error = widget.errorText ?? _uploadError;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('UPI QR Code', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 8),
        if (_selectedBytes case final bytes?)
          Center(
            child: Image.memory(
              bytes,
              key: const Key('property-qr-local-preview'),
              width: 180,
              height: 180,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) => const SizedBox(
                height: 80,
                child: Center(child: Text('QR image preview is unavailable.')),
              ),
            ),
          )
        else if (widget.imageUrl case final url? when url.isNotEmpty)
          Center(
            child: Image.network(
              url,
              key: const Key('property-qr-saved-preview'),
              width: 180,
              height: 180,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) => const SizedBox(
                height: 80,
                child: Center(child: Text('Saved QR image could not load.')),
              ),
            ),
          )
        else
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('Upload a QR image so tenants can scan to pay.'),
          ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const Key('upload-property-qr-image'),
          onPressed: _isUploading ? null : _selectOrRetryUpload,
          icon: const Icon(Icons.upload_outlined),
          label: Text(buttonLabel),
        ),
        if (_isUploading) ...[
          const SizedBox(height: 8),
          LinearProgressIndicator(value: _progress),
          const SizedBox(height: 4),
          Text(
            _progress == null
                ? 'Uploading QR image…'
                : 'Uploading QR image… ${(_progress! * 100).round()}%',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        if (hasImage && !_isUploading)
          TextButton.icon(
            key: const Key('remove-property-qr-image'),
            onPressed: _removeImage,
            icon: const Icon(Icons.delete_outline),
            label: const Text('Remove image'),
          ),
        if (error != null) ...[
          const SizedBox(height: 4),
          Text(
            error,
            key: const Key('property-qr-upload-error'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ],
    );
  }
}
