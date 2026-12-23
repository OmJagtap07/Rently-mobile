import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../models/property_address.dart';
import '../../services/property_qr_upload_repository.dart';
import '../../services/property_service.dart';
import '../../services/property_payment_details.dart';
import '../../widgets/property_qr_image_upload_field.dart';
import '../offerently_dashboard_design.dart';

typedef PropertyPhotosPicker = Future<List<XFile>> Function(int limit);

class AddPropertyScreen extends StatefulWidget {
  const AddPropertyScreen({
    this.propertyRepository,
    this.imageUploadRepository,
    this.pickPropertyPhotos,
    this.pickQrImage,
    super.key,
  });

  final PropertyCreationRepository? propertyRepository;
  final PropertyQrUploadRepository? imageUploadRepository;
  final PropertyPhotosPicker? pickPropertyPhotos;
  final PropertyQrImagePicker? pickQrImage;

  @override
  State<AddPropertyScreen> createState() => _AddPropertyScreenState();
}

class _AddPropertyScreenState extends State<AddPropertyScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _addressController = TextEditingController();
  final _localityController = TextEditingController();
  final _cityController = TextEditingController();
  final _stateController = TextEditingController();
  final _pinCodeController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _upiIdController = TextEditingController();
  final _upiDisplayNameController = TextEditingController();

  String _propertyType = propertyTypes.first;
  final Set<String> _amenities = {};
  final List<String> _photoUrls = [];
  String? _upiQrImageUrl;
  String? _qrValidationError;
  String? _photoUploadError;
  String? _saveError;
  bool _isQrUploading = false;
  bool _isUploadingPhotos = false;
  bool _isSaving = false;
  double? _photoUploadProgress;

  bool get _isBusy => _isSaving || _isUploadingPhotos || _isQrUploading;

  @override
  void dispose() {
    _nameController.dispose();
    _addressController.dispose();
    _localityController.dispose();
    _cityController.dispose();
    _stateController.dispose();
    _pinCodeController.dispose();
    _descriptionController.dispose();
    _upiIdController.dispose();
    _upiDisplayNameController.dispose();
    super.dispose();
  }

  Future<void> _addPhotos() async {
    final remaining = 10 - _photoUrls.length;
    if (remaining <= 0 || _isBusy) return;

    try {
      final picker =
          widget.pickPropertyPhotos ??
          (limit) => ImagePicker().pickMultiImage(limit: limit);
      final pickedFiles = await picker(remaining);
      if (!mounted || pickedFiles.isEmpty) return;
      if (pickedFiles.length > remaining) {
        throw StateError('You can upload up to 10 property photos.');
      }

      setState(() {
        _isUploadingPhotos = true;
        _photoUploadProgress = 0;
        _photoUploadError = null;
        _saveError = null;
      });

      final uploader =
          widget.imageUploadRepository ?? FirebasePropertyQrUploadRepository();
      for (var index = 0; index < pickedFiles.length; index++) {
        final bytes = await pickedFiles[index].readAsBytes();
        final format = propertyQrImageFormat(bytes);
        if (format == null) {
          throw const PropertyQrUploadException(
            'Choose a valid JPG, PNG, or WebP photo.',
          );
        }
        final url = await uploader.upload(
          bytes: bytes,
          format: format,
          onProgress: (sent, total) {
            if (!mounted) return;
            final fileProgress = total == 0 ? 0.0 : sent / total;
            setState(() {
              _photoUploadProgress =
                  (index + fileProgress) / pickedFiles.length;
            });
          },
        );
        if (!mounted) return;
        setState(() => _photoUrls.add(url));
      }
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _photoUploadError = 'Could not upload property photo: $error',
      );
    } finally {
      if (mounted) {
        setState(() {
          _isUploadingPhotos = false;
          _photoUploadProgress = null;
        });
      }
    }
  }

  Future<void> _saveProperty() async {
    if (_isBusy) return;
    if (!_formKey.currentState!.validate()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Complete the required fields before saving.'),
        ),
      );
      return;
    }
    if (_upiQrImageUrl == null) {
      setState(() => _qrValidationError = 'Upload a QR image to continue.');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Upload a UPI QR image before saving.')),
      );
      return;
    }

    setState(() {
      _isSaving = true;
      _saveError = null;
      _qrValidationError = null;
    });

    try {
      await (widget.propertyRepository ?? PropertyService()).createProperty(
        name: _nameController.text,
        propertyAddress: PropertyAddress(
          streetAddress: _addressController.text,
          locality: _localityController.text,
          city: _cityController.text,
          state: _stateController.text,
          pinCode: _pinCodeController.text,
        ),
        upiId: _upiIdController.text,
        upiQrImageUrl: _upiQrImageUrl!,
        upiDisplayName: _upiDisplayNameController.text,
        propertyType: _propertyType,
        description: _descriptionController.text,
        amenities: _amenities.toList(growable: false),
        photoUrls: List<String>.unmodifiable(_photoUrls),
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      final message = 'Could not save property: $error';
      setState(() {
        _isSaving = false;
        _saveError = message;
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: OfferentlyDashboardColors.background,
      appBar: AppBar(
        backgroundColor: OfferentlyDashboardColors.surface,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          tooltip: 'Go back',
          onPressed: _isBusy ? null : () => Navigator.of(context).pop(),
          icon: const Icon(Icons.arrow_back),
        ),
        title: Text(
          'Add Property',
          style: offerentlyDashboardTextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: OfferentlyDashboardColors.primary,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: OfferentlyDashboardColors.surfaceContainer,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: Text(
                    'Rently',
                    style: offerentlyDashboardTextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: OfferentlyDashboardColors.muted,
                      monospace: true,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) => Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: constraints.maxWidth > 480 ? 480 : constraints.maxWidth,
            height: constraints.maxHeight,
            child: Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 28),
                children: [
                  _sectionLabel('Property Type'),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      for (final type in propertyTypes)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: _PropertyTypeOption(
                              key: ValueKey('property-type-$type'),
                              label: type,
                              icon: switch (type) {
                                'Apartment' => Icons.apartment,
                                'House' => Icons.home_outlined,
                                _ => Icons.bed_outlined,
                              },
                              selected: _propertyType == type,
                              onTap: _isBusy
                                  ? null
                                  : () => setState(() => _propertyType = type),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  _sectionLabel('Property Name'),
                  const SizedBox(height: 8),
                  _textField(
                    key: const Key('property-name-field'),
                    controller: _nameController,
                    hint: 'e.g., Enter property name',
                    textCapitalization: TextCapitalization.words,
                    validator: validatePropertyName,
                  ),
                  const SizedBox(height: 20),
                  _sectionLabel('Location & Address'),
                  const SizedBox(height: 8),
                  _textField(
                    key: const Key('property-address-field'),
                    controller: _addressController,
                    hint: 'Street, building, landmark',
                    minLines: 2,
                    maxLines: 3,
                    textCapitalization: TextCapitalization.words,
                    validator: validateStreetAddress,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _textField(
                          key: const Key('property-city-field'),
                          controller: _cityController,
                          hint: 'City',
                          textCapitalization: TextCapitalization.words,
                          validator: validatePropertyCity,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _textField(
                          key: const Key('property-pincode-field'),
                          controller: _pinCodeController,
                          hint: '6-digit pincode',
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(6),
                          ],
                          validator: validatePropertyPinCode,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _textField(
                          key: const Key('property-locality-field'),
                          controller: _localityController,
                          hint: 'Locality',
                          textCapitalization: TextCapitalization.words,
                          validator: validatePropertyLocality,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _textField(
                          key: const Key('property-state-field'),
                          controller: _stateController,
                          hint: 'State',
                          textCapitalization: TextCapitalization.words,
                          validator: validatePropertyState,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      Expanded(child: _sectionLabel('Photos')),
                      Text(
                        '${_photoUrls.length} / 10',
                        style: offerentlyDashboardTextStyle(
                          fontSize: 11,
                          color: OfferentlyDashboardColors.muted,
                          monospace: true,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _AddPhotosButton(
                    isUploading: _isUploadingPhotos,
                    progress: _photoUploadProgress,
                    enabled: !_isBusy && _photoUrls.length < 10,
                    onPressed: _addPhotos,
                  ),
                  if (_photoUploadError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _photoUploadError!,
                      key: const Key('property-photo-upload-error'),
                      style: TextStyle(color: colors.error),
                    ),
                  ],
                  if (_photoUrls.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 84,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _photoUrls.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 10),
                        itemBuilder: (context, index) =>
                            _PropertyPhotoThumbnail(
                              url: _photoUrls[index],
                              onRemove: _isBusy
                                  ? null
                                  : () => setState(
                                      () => _photoUrls.removeAt(index),
                                    ),
                            ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  _sectionLabel('Short Description'),
                  const SizedBox(height: 8),
                  _textField(
                    key: const Key('property-description-field'),
                    controller: _descriptionController,
                    hint: 'Describe the property, neighborhood, or key highlights...',
                    minLines: 3,
                    maxLines: 5,
                    maxLength: 500,
                    textCapitalization: TextCapitalization.sentences,
                  ),
                  const SizedBox(height: 20),
                  _sectionLabel('Amenities'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final amenity in propertyAmenities)
                        FilterChip(
                          label: Text(amenity),
                          selected: _amenities.contains(amenity),
                          onSelected: _isBusy
                              ? null
                              : (selected) => setState(() {
                                  if (selected) {
                                    _amenities.add(amenity);
                                  } else {
                                    _amenities.remove(amenity);
                                  }
                                }),
                          selectedColor: const Color(0xFFB5EEE2)
                              .withValues(alpha: 0.4),
                          checkmarkColor: OfferentlyDashboardColors.primary,
                          side: BorderSide(
                            color: _amenities.contains(amenity)
                                ? OfferentlyDashboardColors.primaryContainer
                                : OfferentlyDashboardColors.outlineVariant,
                          ),
                          labelStyle: offerentlyDashboardTextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: _amenities.contains(amenity)
                                ? OfferentlyDashboardColors.primaryContainer
                                : OfferentlyDashboardColors.muted,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  _sectionLabel('Rent Collection Setup'),
                  const SizedBox(height: 4),
                  Text(
                    'Required to let tenants pay rent through the app.',
                    style: offerentlyDashboardTextStyle(
                      fontSize: 12,
                      color: OfferentlyDashboardColors.muted,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _textField(
                    key: const Key('property-upi-id-field'),
                    controller: _upiIdController,
                    hint: 'name@bank',
                    label: 'Property UPI ID',
                    keyboardType: TextInputType.emailAddress,
                    validator: validateUpiId,
                  ),
                  const SizedBox(height: 12),
                  PropertyQrImageUploadField(
                    imageUrl: _upiQrImageUrl,
                    errorText: _qrValidationError,
                    pickImage: widget.pickQrImage,
                    repository: widget.imageUploadRepository,
                    onChanged: (url) => setState(() {
                      _upiQrImageUrl = url;
                      _qrValidationError = null;
                    }),
                    onUploadingChanged: (uploading) =>
                        setState(() => _isQrUploading = uploading),
                  ),
                  const SizedBox(height: 12),
                  _textField(
                    key: const Key('property-upi-recipient-field'),
                    controller: _upiDisplayNameController,
                    hint: 'Recipient name',
                    label: 'UPI Recipient Name',
                    textCapitalization: TextCapitalization.words,
                    validator: validateUpiDisplayName,
                  ),
                  if (_saveError != null) ...[
                    const SizedBox(height: 16),
                    Text(
                      _saveError!,
                      key: const Key('add-property-error'),
                      style: TextStyle(color: colors.error),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          decoration: BoxDecoration(
            color: OfferentlyDashboardColors.surface.withValues(alpha: 0.97),
            border: Border(
              top: BorderSide(
                color: OfferentlyDashboardColors.outlineVariant.withValues(
                  alpha: 0.3,
                ),
              ),
            ),
          ),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: SizedBox(
            height: 48,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 448),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    key: const Key('save-property-button'),
                    onPressed: _isBusy ? null : _saveProperty,
                    style: FilledButton.styleFrom(
                      backgroundColor:
                          OfferentlyDashboardColors.primaryContainer,
                      foregroundColor: OfferentlyDashboardColors.surface,
                      shape: const StadiumBorder(),
                    ),
                    child: _isSaving
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            'Save Property',
                            style: offerentlyDashboardTextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: OfferentlyDashboardColors.surface,
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sectionLabel(String label) => Text(
    label,
    style: offerentlyDashboardTextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w600,
      color: OfferentlyDashboardColors.text,
    ),
  );

  Widget _textField({
    required Key key,
    required TextEditingController controller,
    required String hint,
    String? label,
    int minLines = 1,
    int maxLines = 1,
    int? maxLength,
    TextInputType? keyboardType,
    TextCapitalization textCapitalization = TextCapitalization.none,
    List<TextInputFormatter>? inputFormatters,
    String? Function(String?)? validator,
  }) {
    return TextFormField(
      key: key,
      controller: controller,
      enabled: !_isBusy,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        filled: true,
        fillColor: OfferentlyDashboardColors.surface,
        counterText: maxLength == null ? null : '',
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 15,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(
            color: OfferentlyDashboardColors.outlineVariant,
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: OfferentlyDashboardColors.outlineVariant.withValues(
              alpha: 0.7,
            ),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(
            color: OfferentlyDashboardColors.secondary,
            width: 1.5,
          ),
        ),
      ),
      keyboardType: keyboardType,
      textCapitalization: textCapitalization,
      inputFormatters: inputFormatters,
      minLines: minLines,
      maxLines: maxLines,
      maxLength: maxLength,
      validator: validator,
      style: offerentlyDashboardTextStyle(
        fontSize: 14,
        color: OfferentlyDashboardColors.text,
      ),
    );
  }
}

class _PropertyTypeOption extends StatelessWidget {
  const _PropertyTypeOption({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final background = selected
        ? OfferentlyDashboardColors.primaryContainer
        : OfferentlyDashboardColors.surface;
    final foreground = selected
        ? OfferentlyDashboardColors.surface
        : OfferentlyDashboardColors.muted;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          constraints: const BoxConstraints(minHeight: 76),
          decoration: BoxDecoration(
            color: background,
            border: Border.all(
              color: selected
                  ? OfferentlyDashboardColors.primaryContainer
                  : OfferentlyDashboardColors.outlineVariant.withValues(
                      alpha: 0.6,
                    ),
            ),
            borderRadius: BorderRadius.circular(12),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 23, color: foreground),
              const SizedBox(height: 5),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: offerentlyDashboardTextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: selected
                      ? OfferentlyDashboardColors.surface
                      : OfferentlyDashboardColors.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddPhotosButton extends StatelessWidget {
  const _AddPhotosButton({
    required this.isUploading,
    required this.progress,
    required this.enabled,
    required this.onPressed,
  });

  final bool isUploading;
  final double? progress;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      key: const Key('add-property-photos-button'),
      onPressed: enabled ? onPressed : null,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(120),
        backgroundColor: OfferentlyDashboardColors.surface,
        side: BorderSide(color: OfferentlyDashboardColors.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: const Color(0xFFB5EEE2).withValues(alpha: 0.4),
            child: isUploading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(
                    Icons.add_photo_alternate_outlined,
                    color: OfferentlyDashboardColors.primaryContainer,
                  ),
          ),
          const SizedBox(height: 8),
          Text(
            isUploading ? 'Uploading property photos' : 'Add property photos',
            style: offerentlyDashboardTextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: OfferentlyDashboardColors.primaryContainer,
            ),
          ),
          Text(
            isUploading
                ? '${((progress ?? 0) * 100).round()}% complete'
                : 'Upload up to 10 photos',
            style: offerentlyDashboardTextStyle(
              fontSize: 12,
              color: OfferentlyDashboardColors.muted,
            ),
          ),
        ],
      ),
    );
  }
}

class _PropertyPhotoThumbnail extends StatelessWidget {
  const _PropertyPhotoThumbnail({required this.url, required this.onRemove});

  final String url;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 84,
      height: 84,
      child: Stack(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.network(
              url,
              width: 84,
              height: 84,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) => Container(
                color: OfferentlyDashboardColors.surfaceLow,
                alignment: Alignment.center,
                child: const Icon(
                  Icons.image_outlined,
                  color: OfferentlyDashboardColors.outline,
                ),
              ),
            ),
          ),
          if (onRemove != null)
            Positioned(
              top: 3,
              right: 3,
              child: IconButton.filled(
                tooltip: 'Remove photo',
                onPressed: onRemove,
                icon: const Icon(Icons.close, size: 15),
                style: IconButton.styleFrom(
                  backgroundColor: OfferentlyDashboardColors.surface,
                  foregroundColor: OfferentlyDashboardColors.text,
                  minimumSize: const Size(26, 26),
                  maximumSize: const Size(26, 26),
                  padding: EdgeInsets.zero,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
