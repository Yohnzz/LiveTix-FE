import 'dart:async';
import 'package:flutter/material.dart';
import '../../../models/approval_models.dart';
import '../../../models/promoter_models.dart';
import '../../../services/ai_backend_service.dart';
import '../../../services/gate_crew_service.dart';
import '../../../services/promoter_data_service.dart';
import '../../../services/supabase_service.dart';
import '../../../utils/image_picker_helper.dart';
import '../../../utils/uuid_utils.dart';
import '../concert_status_detail_screen.dart';
import '../widgets/responsive_promoter_wrapper.dart';
import 'step1_detail_poster_screen.dart';
import 'step2_venue_location_screen.dart';
import 'step3_ticket_pricing_screen.dart';
import 'step4_select_gate_crew_screen.dart';
import 'step4_summary_review_screen.dart';

class AddConcertFlow extends StatefulWidget {
  final int initialStep;
  final PromoterConcertItem? editingConcert;
  final bool isDraftResume;
  final Map<String, String>? savedCrewAssignments;

  const AddConcertFlow({
    super.key,
    this.initialStep = 1,
    this.editingConcert,
    this.isDraftResume = false,
    this.savedCrewAssignments,
  });

  @override
  State<AddConcertFlow> createState() => _AddConcertFlowState();
}

class _AddConcertFlowState extends State<AddConcertFlow> {
  late int _currentStep;
  Timer? _draftDebounce;

  // Step 1 Controllers & State (kosong saat tambah konser baru, terisi saat edit)
  late final TextEditingController _nameController;
  late final TextEditingController _dateTimeController;
  late final TextEditingController _descriptionController;
  late String _genre;
  late String _posterFileName;
  String? _posterDataUrl;
  late String _squareLogoFileName;
  String? _squareLogoDataUrl;
  List<String> _highlights = [];
  List<String> _highlightNames = [];
  List<String> _shortMessages = <String>[];

  // Badge banner disimpulkan otomatis oleh AI dari deskripsi konser.
  // Disimpan deskripsi sumbernya agar badge tidak dibuat ulang setiap kali
  // pengguna bolak-balik ke step ringkasan, sehingga hasil edit tetap aman.
  String? _badgesGeneratedForDescription;
  bool _isGeneratingBadges = false;
  Future<void>? _badgeGenerationTask;

  // Step 2 State
  late String _venueName;
  late String _venueAddress;
  late String _venueSearchQuery;
  late double? _venueLatitude;
  late double? _venueLongitude;
  late String? _venuePlaceId;

  // Step 3 State
  late List<PromoterTicketTier> _ticketTiers;

  // Step 4 State: Pemilihan Gate Crew & Daftar Gate
  Map<String, String> _selectedCrewWithGate = {};
  List<String> _gates = [];
  Map<String, List<String>> _gateCategories = {};

  bool get _isEditMode => widget.editingConcert != null;

  /// Draft lokal belum punya baris di tabel `concerts`. Saat draft ini
  /// diajukan pertama kali, perlakukan sebagai konser baru (request `create`)
  /// agar admin menyetujui/menolak lewat alur yang benar, bukan alur edit.
  bool get _isLocalDraftSubmission =>
      _isEditMode &&
      widget.isDraftResume &&
      (widget.editingConcert?.id.startsWith('draft_') ?? false);

  /// Konser sudah dikirim ke admin, jadi draft lokal tidak boleh ditulis lagi
  /// saat halaman ditutup (itu yang membuat status kembali menjadi Draft).
  bool _hasSubmitted = false;

  @override
  void initState() {
    super.initState();
    _currentStep = widget.initialStep;
    final editing = widget.editingConcert;

    if (editing != null) {
      _nameController = TextEditingController(text: editing.title);
      final dateStr = editing.date;
      final timeStr = editing.time.isNotEmpty ? editing.time : '19:00 WIB';
      final cleanDate = dateStr
          .replaceAll(
            RegExp(r'(\s*[-–—·•|]\s*\d{1,2}[:.]\d{2}(\s*WIB)?)+',
                caseSensitive: false),
            '',
          )
          .trim();
      _dateTimeController = TextEditingController(
        text: cleanDate.isNotEmpty ? '$cleanDate - $timeStr' : dateStr,
      );
      _descriptionController = TextEditingController(text: editing.description);
      _genre = editing.genre.trim().isEmpty ? 'Pop' : editing.genre;
      _posterFileName = editing.posterFileName;
      _posterDataUrl = editing.posterDataUrl;
      _squareLogoFileName = editing.squareLogoFileName;
      _squareLogoDataUrl = editing.squareLogoDataUrl;
      _highlights = List<String>.from(editing.highlights);
      _highlightNames = List<String>.from(editing.highlightNames);
      _shortMessages = List<String>.from(editing.shortMessages);
      _badgesGeneratedForDescription = editing.description.trim();
      _venueName = editing.venueName;
      _venueAddress = editing.venueAddress;
      _venueSearchQuery = editing.venueName;
      _venueLatitude = editing.venueLatitude;
      _venueLongitude = editing.venueLongitude;
      _venuePlaceId = editing.venuePlaceId;
      _ticketTiers = List<PromoterTicketTier>.from(editing.tiers);
      _gates = List<String>.from(editing.gates);
      _gateCategories = Map<String, List<String>>.from(editing.gateCategories);
      if (widget.savedCrewAssignments != null &&
          widget.savedCrewAssignments!.isNotEmpty) {
        _selectedCrewWithGate =
            Map<String, String>.from(widget.savedCrewAssignments!);
      }
    } else {
      _nameController = TextEditingController();
      _dateTimeController = TextEditingController();
      _descriptionController = TextEditingController();
      _genre = 'Pop';
      _posterFileName = '';
      _posterDataUrl = null;
      _squareLogoFileName = '';
      _squareLogoDataUrl = null;
      _highlights = [];
      _highlightNames = [];
      _shortMessages = <String>[];
      _venueName = '';
      _venueAddress = '';
      _venueSearchQuery = '';
      _venueLatitude = null;
      _venueLongitude = null;
      _venuePlaceId = null;
      _ticketTiers = [];
      _gates = [];
      _gateCategories = {};
    }

    _nameController.addListener(_onFormFieldChanged);
    _dateTimeController.addListener(_onFormFieldChanged);
    _descriptionController.addListener(_onFormFieldChanged);

    if (_currentStep == 5) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_generateBadgesFromDescription());
      });
    }
  }

  /// Meminta AI menyimpulkan badge banner dari deskripsi konser.
  /// Dijalankan sekali per versi deskripsi; hasil kosong berarti deskripsi
  /// dianggap belum punya kata kunci menarik, jadi badge dibiarkan kosong.
  Future<void> _generateBadgesFromDescription() {
    if (_isGeneratingBadges) {
      return _badgeGenerationTask ?? Future.value();
    }
    final description = _descriptionController.text.trim();
    if (description.isEmpty ||
        _badgesGeneratedForDescription == description) {
      return Future.value();
    }

    final task = _requestBadges(description);
    _badgeGenerationTask = task;
    return task;
  }

  Future<void> _requestBadges(String description) async {
    setState(() => _isGeneratingBadges = true);

    final badges = await AiBackendService().generateBadges(
      description: description,
      title: _nameController.text.trim(),
      date: _dateTimeController.text.trim(),
      venue: _venueName.trim(),
    );
    if (!mounted) return;

    // Jika deskripsi berubah saat AI bekerja, jangan timpa dengan hasil lama.
    if (_descriptionController.text.trim() != description) {
      setState(() => _isGeneratingBadges = false);
      return;
    }

    setState(() {
      _shortMessages = badges;
      _badgesGeneratedForDescription = description;
      _isGeneratingBadges = false;
    });
    _saveDraftLocally();
  }

  void _onFormFieldChanged() {
    _draftDebounce?.cancel();
    _draftDebounce = Timer(const Duration(milliseconds: 600), () {
      _saveDraftLocally();
    });
  }

  void _saveDraftLocally() {
    if (_hasSubmitted) {
      return;
    }
    if (_isEditMode && !widget.isDraftResume) {
      return;
    }
    final title = _nameController.text.trim();
    final venue = _venueName.trim();
    if (title.isEmpty && venue.isEmpty && _currentStep == 1) {
      return;
    }

    final rawDateText = _dateTimeController.text.trim();
    final cleanDate = rawDateText
        .replaceAll(
          RegExp(r'(\s*[-–—·•|]\s*\d{1,2}[:.]\d{2}(\s*WIB)?)+',
              caseSensitive: false),
          '',
        )
        .trim();
    final timeMatch = RegExp(r'(\d{1,2}[:.]\d{2}\s*WIB)', caseSensitive: false)
        .firstMatch(rawDateText);
    final resolvedTime = timeMatch != null ? timeMatch.group(1)! : '19:00 WIB';

    final draftItem = PromoterConcertItem(
      id: widget.editingConcert?.id ??
          'draft_${PromoterDataService().currentUserId}',
      title: title.isNotEmpty ? title : '(Draft) Konser Baru',
      dateAndVenue:
          '${cleanDate.isNotEmpty ? cleanDate : "Jadwal Belum Ditentukan"} · ${venue.isNotEmpty ? venue : "Lokasi Belum Dipilih"}',
      date: cleanDate,
      time: resolvedTime,
      venueName: venue,
      venueAddress: _venueAddress,
      venueLatitude: _venueLatitude,
      venueLongitude: _venueLongitude,
      venuePlaceId: _venuePlaceId,
      description: _descriptionController.text.trim(),
      genre: _genre,
      posterFileName: _posterFileName,
      squareLogoFileName: _squareLogoFileName,
      posterDataUrl: _posterDataUrl,
      squareLogoDataUrl: _squareLogoDataUrl,
      highlights: _highlights,
      highlightNames: _highlightNames,
      shortMessages: _shortMessages,
      status: ConcertStatus.draft,
      likesCount: '0',
      tiers: _ticketTiers,
      gates: _gates.isNotEmpty
          ? _gates
          : _selectedCrewWithGate.values.toSet().toList(),
      gateCategories: _gateCategories,
      cancellationStatus: ConcertCancellationStatus.none,
      cancellationCategory: '',
      cancellationReason: '',
      cancellationSubmissionDate: '',
      ticketsSold: 0,
      affectedBuyersCount: 0,
      totalRefundAmount: 0,
      refundDoneCount: 0,
      refundProcessingCount: 0,
      refundPendingAccountCount: 0,
      isCompleted: false,
      grossRevenue: 0,
    );

    PromoterDataService().saveConcertDraft(
      draftItem: draftItem,
      currentStep: _currentStep,
      selectedCrewWithGate: _selectedCrewWithGate,
    );
  }

  @override
  void dispose() {
    _draftDebounce?.cancel();
    _saveDraftLocally();
    _nameController.removeListener(_onFormFieldChanged);
    _dateTimeController.removeListener(_onFormFieldChanged);
    _descriptionController.removeListener(_onFormFieldChanged);
    _nameController.dispose();
    _dateTimeController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  void _onBack() {
    _saveDraftLocally();
    if (_currentStep > 1) {
      setState(() => _currentStep--);
    } else {
      Navigator.pop(context);
    }
  }

  void _showWarning(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: Colors.white, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        backgroundColor: const Color(0xFFC2185B),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  /// Validasi jangka waktu minimal pengajuan terhadap tanggal konser.
  /// Konser baru minimal 2 minggu sebelum acara, pengajuan edit minimal 1 minggu.
  bool _isConcertDateAllowed(String rawDateTime, {required bool isEdit}) {
    final cleanDate = rawDateTime
        .replaceAll(
          RegExp(r'(\s*[-–—·•|]\s*\d{1,2}[:.]\d{2}(\s*WIB)?)+',
              caseSensitive: false),
          '',
        )
        .trim();
    final timeMatch = RegExp(r'(\d{1,2}[:.]\d{2}\s*WIB)', caseSensitive: false)
        .firstMatch(rawDateTime);
    final eventDate = GateCrewService.parseConcertDateTime(
      cleanDate.isNotEmpty ? cleanDate : rawDateTime,
      timeMatch?.group(1),
    );
    if (eventDate == null) {
      _showWarning(
        'Tanggal konser tidak valid. Silakan pilih ulang tanggal dari kalender.',
      );
      return false;
    }

    final minDays =
        isEdit ? concertEditLeadTimeDays : concertCreateLeadTimeDays;
    final deadline = eventDate.subtract(Duration(days: minDays));
    if (DateTime.now().isAfter(deadline)) {
      _showWarning(isEdit
          ? 'Perubahan konser tidak dapat diajukan karena jangka waktu minimal 1 minggu sebelum konser.'
          : 'Konser tidak dapat ditambahkan karena jangka waktu minimal 2 minggu sebelum konser.');
      return false;
    }
    return true;
  }

  void _onNext() {
    // Validasi Step 1: Informasi Dasar, Logo & Poster
    if (_currentStep == 1) {
      if (_nameController.text.trim().isEmpty) {
        _showWarning('Nama konser wajib diisi sebelum melanjutkan.');
        return;
      }
      if (_dateTimeController.text.trim().isEmpty) {
        _showWarning('Silakan pilih tanggal & waktu konser dari kalender.');
        return;
      }
      if (!_isConcertDateAllowed(_dateTimeController.text,
          isEdit: _isEditMode)) {
        return;
      }
      if (_descriptionController.text.trim().isEmpty) {
        _showWarning('Deskripsi acara wajib diisi.');
        return;
      }
      if (_squareLogoFileName.isEmpty && _squareLogoDataUrl == null) {
        _showWarning('Silakan pilih gambar logo persegi (1:1) konser.');
        return;
      }
      if (_posterFileName.isEmpty && _posterDataUrl == null) {
        _showWarning('Silakan pilih poster highlight konser (16:9).');
        return;
      }
    }

    // Validasi Step 2: Lokasi & Venue
    if (_currentStep == 2) {
      if (_venueName.trim().isEmpty) {
        _showWarning('Silakan pilih lokasi konser di peta atau ketik nama tempat.');
        return;
      }
      final lat = _venueLatitude;
      final lng = _venueLongitude;
      if (lat == null ||
          lng == null ||
          lat.isNaN ||
          lng.isNaN ||
          (lat == 0 && lng == 0)) {
        _showWarning(
          'Lokasi venue belum memiliki koordinat. Pilih lewat pencarian, ketuk peta, geser pin, atau gunakan GPS.',
        );
        return;
      }
    }

    // Validasi Step 3: Kategori Tiket
    if (_currentStep == 3) {
      if (_ticketTiers.isEmpty) {
        _showWarning('Silakan buat minimal 1 kategori tiket konser.');
        return;
      }
    }

    if (_currentStep < 5) {
      setState(() => _currentStep++);
      _saveDraftLocally();
      if (_currentStep == 5) {
        unawaited(_generateBadgesFromDescription());
      }
    }
  }

  Future<void> _pickPosterFile() async {
    final picked = await ImagePickerHelper.pickImage();
    if (picked != null) {
      setState(() {
        _posterFileName = picked.name;
        _posterDataUrl = picked.dataUrl;
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Poster terpilih: ${picked.name} (${picked.formattedSize})'),
          backgroundColor: const Color(0xFFC2185B),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _removePosterFile() {
    setState(() {
      _posterFileName = '';
      _posterDataUrl = null;
    });
  }

  Future<void> _pickSquareLogoFile() async {
    final picked = await ImagePickerHelper.pickImage();
    if (picked != null) {
      setState(() {
        _squareLogoFileName = picked.name;
        _squareLogoDataUrl = picked.dataUrl;
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Logo 1:1 terpilih: ${picked.name} (${picked.formattedSize})'),
          backgroundColor: const Color(0xFF1B2A8C),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _removeSquareLogoFile() {
    setState(() {
      _squareLogoFileName = '';
      _squareLogoDataUrl = null;
    });
  }

  Future<void> _addHighlightFile() async {
    final picked = await ImagePickerHelper.pickImage();
    if (picked != null) {
      setState(() {
        _highlights.add(picked.dataUrl);
        _highlightNames.add(picked.name);
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Highlight #${_highlights.length} ditambahkan: ${picked.name}'),
          backgroundColor: const Color(0xFF1B2A8C),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _editHighlightFile(int index) async {
    if (index < 0 || index >= _highlights.length) return;
    final picked = await ImagePickerHelper.pickImage();
    if (picked != null) {
      setState(() {
        _highlights[index] = picked.dataUrl;
        if (index < _highlightNames.length) {
          _highlightNames[index] = picked.name;
        } else {
          _highlightNames.add(picked.name);
        }
      });
    }
  }

  void _removeHighlightFile(int index) {
    if (index >= 0 && index < _highlights.length) {
      setState(() {
        _highlights.removeAt(index);
        if (index < _highlightNames.length) {
          _highlightNames.removeAt(index);
        }
      });
    }
  }

  Future<bool> _showEditConfirmationDialog() async {
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => Theme(
        data: ThemeData.light(),
        child: AlertDialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.white,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF1B2A8C).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.admin_panel_settings_rounded,
                  color: Color(0xFF1B2A8C),
                  size: 22,
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Konfirmasi Perubahan',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
            ],
          ),
          content: const Text(
            'Semua yang telah diedit akan diajukan ke Admin untuk ditinjau dan disetujui.',
            style: TextStyle(
              fontSize: 13.5,
              color: Color(0xFF334155),
              height: 1.45,
              fontWeight: FontWeight.w500,
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.pop(dialogCtx, false),
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF475569),
                side: const BorderSide(color: Color(0xFFCBD5E1)),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text(
                'Kembali',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(dialogCtx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF1B2A8C),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text(
                'Lanjutkan',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
    return confirmed == true;
  }

  bool _isSubmitting = false;

  void _submitConcert([Map<String, String>? invitedCrew]) async {
    if (_isSubmitting) return;

    // Pastikan badge hasil AI sudah selesai sebelum konser disimpan.
    final badgeTask = _badgeGenerationTask;
    if (badgeTask != null) {
      await badgeTask;
      if (!mounted) return;
    }
    setState(() => _isSubmitting = true);
    final service = PromoterDataService();

    if (_isEditMode && !_isLocalDraftSubmission) {
      final proceed = await _showEditConfirmationDialog();
      if (!proceed || !mounted) return;

      final original = widget.editingConcert!;
      final resolvedTitle = _nameController.text.trim().isNotEmpty
          ? _nameController.text.trim()
          : original.title;
      final resolvedVenue =
          _venueName.trim().isNotEmpty ? _venueName.trim() : original.venueName;
      final rawDateText = _dateTimeController.text.trim().isNotEmpty
          ? _dateTimeController.text.trim()
          : original.date;
      final cleanDate = rawDateText
          .replaceAll(
            RegExp(r'(\s*[-–—·•|]\s*\d{1,2}[:.]\d{2}(\s*WIB)?)+',
                caseSensitive: false),
            '',
          )
          .trim();
      final timeMatch = RegExp(r'(\d{1,2}[:.]\d{2}\s*WIB)', caseSensitive: false)
          .firstMatch(rawDateText);
      final resolvedTime = timeMatch != null
          ? timeMatch.group(1)!
          : (original.time.isNotEmpty ? original.time : '19:00 WIB');
      final resolvedDate = cleanDate.isNotEmpty ? cleanDate : rawDateText;

      if (!_isConcertDateAllowed('$resolvedDate $resolvedTime',
          isEdit: true)) {
        if (mounted) setState(() => _isSubmitting = false);
        return;
      }

      final updatedConcert = original.copyWith(
        title: resolvedTitle,
        dateAndVenue: '$resolvedDate · $resolvedVenue',
        date: resolvedDate,
        time: resolvedTime,
        venueName: resolvedVenue,
        venueAddress: _venueAddress.trim().isNotEmpty
            ? _venueAddress.trim()
            : original.venueAddress,
        venueLatitude: _venueLatitude ?? original.venueLatitude,
        venueLongitude: _venueLongitude ?? original.venueLongitude,
        venuePlaceId: _venuePlaceId ?? original.venuePlaceId,
        clearVenuePlaceId: _venuePlaceId == null,
        description: _descriptionController.text.trim(),
        genre: _genre,
        posterFileName: _posterFileName.isNotEmpty
            ? _posterFileName
            : original.posterFileName,
        posterDataUrl: _posterDataUrl ?? original.posterDataUrl,
        squareLogoFileName: _squareLogoFileName.isNotEmpty
            ? _squareLogoFileName
            : original.squareLogoFileName,
        squareLogoDataUrl: _squareLogoDataUrl ?? original.squareLogoDataUrl,
        highlights: _highlights.isNotEmpty ? _highlights : original.highlights,
        highlightNames:
            _highlightNames.isNotEmpty ? _highlightNames : original.highlightNames,
        shortMessages: _shortMessages,
        status: ConcertStatus.menunggu,
        tiers: _ticketTiers.isNotEmpty ? _ticketTiers : original.tiers,
        gates: _gates.isNotEmpty ? _gates : original.gates,
        gateCategories: _gateCategories.isNotEmpty
            ? _gateCategories
            : original.gateCategories,
      );

      final updateResult = await service.updateConcert(
        updatedConcert,
        requiresAdminApproval: true,
      );
      if (!updateResult.success) {
        if (mounted) {
          setState(() => _isSubmitting = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                updateResult.errorMessage ?? 'Gagal menyimpan perubahan konser.',
              ),
              backgroundColor: Colors.red.shade700,
            ),
          );
        }
        return;
      }

      await service.clearConcertDraft();

    if (invitedCrew != null && invitedCrew.isNotEmpty) {
        for (final entry in invitedCrew.entries) {
          await GateCrewService().inviteCrewToConcert(
            crewId: entry.key,
            concertId: updatedConcert.id,
            concertTitle: updatedConcert.title,
            venue: updatedConcert.venueName,
            gateName: entry.value,
          );
        }
      }

      if (SupabaseService.isInitialized) {
        await service.fetchPromoterConcertsFromSupabase();
      }

      if (widget.isDraftResume) {
        await service.clearConcertDraft();
      }

      if (!mounted) return;
      _hasSubmitted = true;
      setState(() => _isSubmitting = false);
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => ConcertStatusDetailScreen(
            concertTitle: updatedConcert.title,
            status: ConcertStatus.menunggu,
          ),
        ),
      );
      return;
    }

    final resolvedTitle = _nameController.text.trim().isNotEmpty
        ? _nameController.text.trim()
        : 'Konser Baru LiveTix';
    final resolvedVenue =
        _venueName.trim().isNotEmpty ? _venueName.trim() : 'Venue Konser';
    final rawNewDate = _dateTimeController.text.trim().isNotEmpty
        ? _dateTimeController.text.trim()
        : 'Jadwal Segera Diumumkan';
    final cleanNewDate = rawNewDate
        .replaceAll(
          RegExp(r'(\s*[-–—·•|]\s*\d{1,2}[:.]\d{2}(\s*WIB)?)+',
              caseSensitive: false),
          '',
        )
        .trim();
    final newTimeMatch = RegExp(r'(\d{1,2}[:.]\d{2}\s*WIB)', caseSensitive: false)
        .firstMatch(rawNewDate);
    final resolvedNewTime =
        newTimeMatch != null ? newTimeMatch.group(1)! : '19:00 WIB';
    final resolvedDate = cleanNewDate.isNotEmpty ? cleanNewDate : rawNewDate;

    if (!_isConcertDateAllowed('$resolvedDate $resolvedNewTime',
        isEdit: false)) {
      if (mounted) setState(() => _isSubmitting = false);
      return;
    }

    final assignedGates = _gates.isNotEmpty
        ? _gates
        : (invitedCrew?.values
                .map((v) => v.trim())
                .where((v) => v.isNotEmpty)
                .toSet()
                .toList() ??
            const <String>[]);

    final newConcert = PromoterConcertItem(
      id: UuidUtils.generateV4(),
      title: resolvedTitle,
      dateAndVenue: '$resolvedDate · $resolvedVenue',
      date: resolvedDate,
      time: resolvedNewTime,
      venueName: resolvedVenue,
      venueAddress: _venueAddress.trim(),
      venueLatitude: _venueLatitude,
      venueLongitude: _venueLongitude,
      venuePlaceId: _venuePlaceId,
      description: _descriptionController.text.trim(),
      genre: _genre,
      posterFileName:
          _posterFileName.isNotEmpty ? _posterFileName : 'poster_konser.png',
      posterDataUrl: _posterDataUrl,
      squareLogoFileName:
          _squareLogoFileName.isNotEmpty ? _squareLogoFileName : 'logo_1x1.png',
      squareLogoDataUrl: _squareLogoDataUrl,
      highlights: _highlights,
      highlightNames: _highlightNames,
      shortMessages: _shortMessages,
      status: ConcertStatus.menunggu,
      likesCount: '0',
      tiers: _ticketTiers,
      gates: assignedGates,
      gateCategories: _gateCategories,
    );

    final saveResult = await service.addConcert(newConcert);
    if (!saveResult.success) {
      if (mounted) {
        setState(() => _isSubmitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              saveResult.errorMessage ??
                  'Gagal menyimpan konser ke database Supabase.',
            ),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
      return;
    }

    await service.clearConcertDraft();

    if (invitedCrew != null && invitedCrew.isNotEmpty) {
      for (final entry in invitedCrew.entries) {
        await GateCrewService().inviteCrewToConcert(
          crewId: entry.key,
          concertId: newConcert.id,
          concertTitle: newConcert.title,
          venue: newConcert.venueName,
          gateName: entry.value,
        );
      }
    }

    if (SupabaseService.isInitialized) {
      await service.fetchPromoterConcertsFromSupabase();
    }

    if (!mounted) return;
    _hasSubmitted = true;
    setState(() => _isSubmitting = false);

    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => ConcertStatusDetailScreen(
          concertTitle: newConcert.title,
          status: ConcertStatus.menunggu,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget activeScreen;

    switch (_currentStep) {
      case 1:
        activeScreen = Step1DetailPosterScreen(
          nameController: _nameController,
          dateTimeController: _dateTimeController,
          descriptionController: _descriptionController,
          initialGenre: _genre,
          onGenreChanged: (value) {
            setState(() => _genre = value);
            _saveDraftLocally();
          },
          posterFileName: _posterFileName,
          posterDataUrl: _posterDataUrl,
          squareLogoFileName: _squareLogoFileName,
          squareLogoDataUrl: _squareLogoDataUrl,
          highlights: _highlights,
          highlightNames: _highlightNames,
          onPickPoster: _pickPosterFile,
          onRemovePoster: _removePosterFile,
          onPickSquareLogo: _pickSquareLogoFile,
          onRemoveSquareLogo: _removeSquareLogoFile,
          onAddHighlight: _addHighlightFile,
          onEditHighlight: _editHighlightFile,
          onRemoveHighlight: _removeHighlightFile,
          onNext: _onNext,
          onBack: _onBack,
          isEditMode: _isEditMode,
        );
        break;
      case 2:
        activeScreen = Step2VenueLocationScreen(
          venueName: _venueName,
          venueAddress: _venueAddress,
          venueSearchQuery: _venueSearchQuery,
          initialLatitude: _venueLatitude,
          initialLongitude: _venueLongitude,
          onVenueChanged: (name, address, query) {
            setState(() {
              _venueName = name;
              _venueAddress = address;
              _venueSearchQuery = query;
            });
          },
          onCoordinatesChanged: (latitude, longitude) {
            setState(() {
              _venueLatitude = latitude;
              _venueLongitude = longitude;
            });
          },
          onPlaceIdChanged: (placeId) {
            setState(() => _venuePlaceId = placeId);
          },
          onNext: _onNext,
          onBack: _onBack,
        );
        break;
      case 3:
        activeScreen = Step3TicketPricingScreen(
          tiers: _ticketTiers,
          onTiersChanged: (updated) => setState(() => _ticketTiers = updated),
          onNext: _onNext,
          onBack: _onBack,
        );
        break;
      case 4:
        activeScreen = Step4SelectGateCrewScreen(
          selectedCrewWithGate: _selectedCrewWithGate,
          initialGates: _gates,
          availableCategories: _ticketTiers.map((t) => t.name).toList(),
          initialGateCategories: _gateCategories,
          onGateCategoriesChanged: (updated) {
            setState(() => _gateCategories = updated);
            _saveDraftLocally();
          },
          onGatesChanged: (gates) {
            setState(() => _gates = gates);
            _saveDraftLocally();
          },
          onCrewAssignmentsChanged: (updated) {
            setState(() => _selectedCrewWithGate = updated);
            _saveDraftLocally();
          },
          onNext: _onNext,
          onBack: _onBack,
        );
        break;
      case 5:
      default:
        activeScreen = Step4SummaryReviewScreen(
          concertTitle: _nameController.text.trim(),
          concertDate: _dateTimeController.text.trim(),
          concertDescription: _descriptionController.text.trim(),
          posterFileName: _posterFileName,
          posterDataUrl: _posterDataUrl,
          squareLogoFileName: _squareLogoFileName,
          squareLogoDataUrl: _squareLogoDataUrl,
          highlights: _highlights,
          highlightNames: _highlightNames,
          venueName: _venueName,
          venueAddress: _venueAddress,
          tiers: _ticketTiers,
          gateOptions: _gates.isNotEmpty
              ? _gates
              : _selectedCrewWithGate.values.toSet().toList(),
          initialInvitedCrew: _selectedCrewWithGate,
          shortMessages: _shortMessages,
          isBadgesLoading: _isGeneratingBadges,
          onShortMessagesChanged: (msgs) {
            setState(() => _shortMessages = msgs);
            _saveDraftLocally();
          },
          onSubmit: _submitConcert,
          onBack: _onBack,
          isEditMode: _isEditMode,
          isSubmitting: _isSubmitting,
        );
        break;
    }

    return ResponsivePromoterWrapper(
      child: activeScreen,
    );
  }
}
