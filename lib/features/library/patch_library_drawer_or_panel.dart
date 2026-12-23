import 'package:flutter/material.dart';

import '../../models/device_family.dart';
import '../../models/patch.dart';
import '../../models/patch_diff.dart';
import '../editor/patch_diff_dialog.dart';
import '../editor/patch_editor_controller.dart';
import '../editor/unsaved_changes_dialog.dart';
import '../editor/write_to_slot_dialog.dart';
import '../setlist/setlist_browser_widget.dart';
import '../setlist/setlist_controller.dart';
import '../theme/studio_theme.dart';
import 'bank_manager_dialog.dart';
import 'hardware_bank_browser_widget.dart';
import 'patch_export_dialog.dart';
import 'patch_import_dialog.dart';
import 'patch_library_controller.dart';

/// Responsive preset library and hardware bank browser showing search, device filters,
/// tags, patch cards with load/export/delete capabilities, and hardware slot management.
class PatchLibraryDrawerOrPanel extends StatefulWidget {
  final PatchLibraryController libraryController;
  final PatchEditorController editorController;
  final SetlistController? setlistController;
  final bool isPanel; // true if side panel, false if in drawer / bottom sheet
  final int initialTabIndex;
  final double panelWidth;

  const PatchLibraryDrawerOrPanel({
    super.key,
    required this.libraryController,
    required this.editorController,
    this.setlistController,
    this.isPanel = true,
    this.initialTabIndex = 0,
    this.panelWidth = 340,
  });

  @override
  State<PatchLibraryDrawerOrPanel> createState() => _PatchLibraryDrawerOrPanelState();
}

class _PatchLibraryDrawerOrPanelState extends State<PatchLibraryDrawerOrPanel> {
  late int _selectedTabIndex;

  PatchLibraryController get libraryController => widget.libraryController;
  PatchEditorController get editorController => widget.editorController;

  @override
  void initState() {
    super.initState();
    _selectedTabIndex = widget.initialTabIndex;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.libraryController,
      builder: (context, _) {
        final patches = widget.libraryController.patches;
        final selectedFamily = widget.libraryController.deviceFilter;

        return Container(
          width: widget.isPanel ? widget.panelWidth : double.infinity,
          decoration: BoxDecoration(
            color: StudioTheme.surface,
            border: widget.isPanel
                ? const Border(
                    left: BorderSide(color: StudioTheme.surfaceBorder, width: 1),
                  )
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Segmented Tab Toggle: [Local Presets] | [Hardware Bank] | [Setlists]
              Container(
                margin: const EdgeInsets.fromLTRB(12, 6, 12, 2),
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: StudioTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: StudioTheme.surfaceBorder),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        key: const Key('library_tab_local'),
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => setState(() => _selectedTabIndex = 0),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: _selectedTabIndex == 0 ? StudioTheme.surface : Colors.transparent,
                            borderRadius: BorderRadius.circular(6),
                            border: _selectedTabIndex == 0
                                ? Border.all(color: StudioTheme.surfaceBorder)
                                : null,
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.folder,
                                  size: 14,
                                  color: _selectedTabIndex == 0
                                      ? StudioTheme.colorPrimaryAction
                                      : Colors.grey,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'Presets',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: _selectedTabIndex == 0 ? Colors.white : Colors.grey,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: InkWell(
                        key: const Key('library_tab_hardware'),
                        borderRadius: BorderRadius.circular(6),
                        onTap: () => setState(() => _selectedTabIndex = 1),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: _selectedTabIndex == 1 ? StudioTheme.surface : Colors.transparent,
                            borderRadius: BorderRadius.circular(6),
                            border: _selectedTabIndex == 1
                                ? Border.all(color: StudioTheme.surfaceBorder)
                                : null,
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.memory,
                                  size: 14,
                                  color: _selectedTabIndex == 1
                                      ? StudioTheme.colorHardwareAction
                                      : Colors.grey,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'HW Bank',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: _selectedTabIndex == 1 ? Colors.white : Colors.grey,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (widget.setlistController != null)
                      Expanded(
                        child: InkWell(
                          key: const Key('library_tab_setlists'),
                          borderRadius: BorderRadius.circular(6),
                          onTap: () => setState(() => _selectedTabIndex = 2),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: _selectedTabIndex == 2 ? StudioTheme.surface : Colors.transparent,
                              borderRadius: BorderRadius.circular(6),
                              border: _selectedTabIndex == 2
                                  ? Border.all(color: StudioTheme.surfaceBorder)
                                  : null,
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.queue_music,
                                    size: 14,
                                    color: _selectedTabIndex == 2
                                        ? StudioTheme.colorActive
                                        : Colors.grey,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    'Setlists',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: _selectedTabIndex == 2 ? Colors.white : Colors.grey,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),

              // Active Tab Content
              Expanded(
                child: _selectedTabIndex == 1
                    ? HardwareBankBrowserWidget(
                        connectionController: widget.editorController.connectionController,
                        editorController: widget.editorController,
                        libraryController: widget.libraryController,
                        isPanel: false,
                      )
                    : (_selectedTabIndex == 2 && widget.setlistController != null)
                        ? SetlistBrowserWidget(
                            setlistController: widget.setlistController!,
                          )
                        : _buildLocalLibraryContent(context, patches, selectedFamily),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildLocalLibraryContent(
    BuildContext context,
    List<Patch> patches,
    DeviceFamily? selectedFamily,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
              // Header
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: Row(
                  children: [
                    const Icon(Icons.library_music, size: 18, color: StudioTheme.colorPrimaryAction),
                    const SizedBox(width: 6),
                    const Expanded(
                      child: Text(
                        'PRESET LIBRARY',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.8,
                          color: Colors.white,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      key: const Key('open_bank_manager_button'),
                      icon: const Icon(
                        Icons.swap_horiz,
                        size: 20,
                        color: StudioTheme.colorHardwareAction,
                      ),
                      tooltip: 'Open Side-by-Side Bank Manager',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: () => BankManagerDialog.show(
                        context,
                        libraryController: libraryController,
                        editorController: editorController,
                        connectionController: editorController.connectionController,
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      key: const Key('export_library_button'),
                      icon: const Icon(
                        Icons.file_upload_outlined,
                        size: 20,
                        color: StudioTheme.colorPrimaryAction,
                      ),
                      tooltip: 'Export Library',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: patches.isEmpty
                          ? null
                          : () => showDialog<bool>(
                                context: context,
                                builder: (_) => PatchExportDialog.library(
                                  libraryController: libraryController,
                                  patches: patches,
                                  title: 'Export Preset Library (${patches.length})',
                                ),
                              ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      key: const Key('import_preset_button'),
                      icon: const Icon(
                        Icons.file_download_outlined,
                        size: 20,
                        color: StudioTheme.colorPrimaryAction,
                      ),
                      tooltip: 'Import Patches (.json, .zptc, .syx)',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: () => _showImportDialog(context),
                    ),
                    const SizedBox(width: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: StudioTheme.surfaceElevated,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: StudioTheme.surfaceBorder),
                      ),
                      child: Text(
                        '${patches.length}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: StudioTheme.colorPrimaryAction,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Search Bar
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: TextField(
                  key: const Key('library_search_input'),
                  decoration: InputDecoration(
                    hintText: 'Search presets...',
                    hintStyle: const TextStyle(fontSize: 13, color: Colors.grey),
                    prefixIcon: const Icon(Icons.search, size: 18, color: Colors.grey),
                    suffixIcon: libraryController.searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 16),
                            onPressed: () => libraryController.setSearchQuery(''),
                          )
                        : null,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                  onChanged: (text) => libraryController.setSearchQuery(text),
                ),
              ),

              // Device Family Filter Dropdown
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
                child: InputDecorator(
                  decoration: InputDecoration(
                    labelText: 'Device',
                    labelStyle: const TextStyle(fontSize: 11, color: Colors.grey),
                    filled: true,
                    fillColor: StudioTheme.surfaceElevated,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: StudioTheme.surfaceBorder),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: StudioTheme.surfaceBorder),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: StudioTheme.colorPrimaryAction),
                    ),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<DeviceFamily?>(
                      key: const Key('library_device_filter_dropdown'),
                      value: selectedFamily,
                      isDense: true,
                      isExpanded: true,
                      dropdownColor: StudioTheme.surfaceElevated,
                      style: const TextStyle(fontSize: 12, color: Colors.white),
                      items: const [
                        DropdownMenuItem<DeviceFamily?>(
                          value: null,
                          child: Text('All Devices'),
                        ),
                        DropdownMenuItem<DeviceFamily?>(
                          value: DeviceFamily.zoomMs60bPlus,
                          child: Text('Zoom MS-60B+'),
                        ),
                        DropdownMenuItem<DeviceFamily?>(
                          value: DeviceFamily.zoomMs50gPlus,
                          child: Text('Zoom MS-50G+'),
                        ),
                        DropdownMenuItem<DeviceFamily?>(
                          value: DeviceFamily.zoomMs70cdrPlus,
                          child: Text('Zoom MS-70CDR+'),
                        ),
                        DropdownMenuItem<DeviceFamily?>(
                          value: DeviceFamily.zoomMs200dPlus,
                          child: Text('Zoom MS-200D+'),
                        ),
                        DropdownMenuItem<DeviceFamily?>(
                          value: DeviceFamily.zoomB1xFour,
                          child: Text('Zoom B1X FOUR'),
                        ),
                        DropdownMenuItem<DeviceFamily?>(
                          value: DeviceFamily.zoomB1Four,
                          child: Text('Zoom B1 FOUR'),
                        ),
                        DropdownMenuItem<DeviceFamily?>(
                          value: DeviceFamily.zoomG1xFour,
                          child: Text('Zoom G1X FOUR'),
                        ),
                        DropdownMenuItem<DeviceFamily?>(
                          value: DeviceFamily.zoomG1Four,
                          child: Text('Zoom G1 FOUR'),
                        ),
                        DropdownMenuItem<DeviceFamily?>(
                          value: DeviceFamily.line6BassPodPro,
                          child: Text('Line 6 Bass Pod Pro'),
                        ),
                      ],
                      onChanged: (family) => libraryController.setDeviceFilter(family),
                    ),
                  ),
                ),
              ),

              // Multi-Select Tag Checkbox Dropdown
              _buildTagFilterBar(context),
              const Divider(color: StudioTheme.surfaceBorder, height: 1),

              // Preset List + Hardware Slot Drop Target
              Expanded(
                child: DragTarget<HardwareSlotDragPayload>(
                  key: const Key('library_panel_drop_zone'),
                  onWillAcceptWithDetails: (_) => true,
                  onAcceptWithDetails: (details) => handleHardwareSlotDropToLibrary(
                    context,
                    payload: details.data,
                    libraryController: libraryController,
                  ),
                  builder: (context, candidateData, _) {
                    final isHovering = candidateData.isNotEmpty;
                    return Container(
                      decoration: BoxDecoration(
                        color: isHovering
                            ? StudioTheme.colorPrimaryAction.withValues(alpha: 0.08)
                            : Colors.transparent,
                        border: isHovering
                            ? Border.all(
                                color: StudioTheme.colorPrimaryAction,
                                width: 1.5,
                              )
                            : null,
                      ),
                      child: libraryController.isLoading
                          ? const Center(child: CircularProgressIndicator())
                          : patches.isEmpty
                              ? Center(
                                  child: Padding(
                                    padding: const EdgeInsets.all(24),
                                    child: Text(
                                      libraryController.searchQuery.isNotEmpty ||
                                              selectedFamily != null ||
                                              libraryController.selectedTags.isNotEmpty
                                          ? 'No presets matching filters'
                                          : 'Library is empty',
                                      style: const TextStyle(
                                        color: Colors.grey,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                )
                              : ListView.separated(
                                  key: const Key('preset_list_view'),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  itemCount: patches.length,
                                  separatorBuilder: (context, index) =>
                                      const SizedBox(height: 8),
                                  itemBuilder: (context, index) {
                                    final patch = patches[index];
                                    return _buildPatchCard(context, patch);
                                  },
                                ),
                    );
                  },
                ),
              ),
            ],
          );
  }

  static String _buildTagFilterSummary(Set<String> selectedTags) {
    if (selectedTags.isEmpty) return 'All Tags';
    if (selectedTags.length == 1) return selectedTags.first;
    return 'Tags (${selectedTags.length})';
  }

  Widget _buildTagFilterBar(BuildContext context) {
    final availableTags = libraryController.availableTags;
    final selectedTags = libraryController.selectedTags;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      child: Row(
        children: [
          Expanded(
            child: MenuAnchor(
              key: const Key('library_tags_menu_anchor'),
              style: MenuStyle(
                backgroundColor: WidgetStateProperty.all(
                  StudioTheme.surfaceElevated,
                ),
              ),
              menuChildren: [
                if (selectedTags.isNotEmpty)
                  MenuItemButton(
                    key: const Key('library_clear_tags_menu_item'),
                    closeOnActivate: false,
                    leadingIcon: const Icon(
                      Icons.clear_all,
                      size: 16,
                      color: StudioTheme.colorPrimaryAction,
                    ),
                    onPressed: () => libraryController.clearTags(),
                    child: const Text(
                      'Clear tags',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                if (availableTags.isEmpty)
                  const MenuItemButton(
                    onPressed: null,
                    child: Text(
                      'No tags in library',
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  )
                else
                  for (final tag in availableTags)
                    CheckboxMenuButton(
                      key: Key('library_tag_checkbox_$tag'),
                      closeOnActivate: false,
                      value: selectedTags.contains(tag),
                      onChanged: (_) => libraryController.toggleTag(tag),
                      child: Text(
                        '#$tag',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
              ],
              builder: (context, controller, child) {
                return OutlinedButton(
                  key: const Key('library_tags_dropdown_button'),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: StudioTheme.surfaceElevated,
                    side: BorderSide(
                      color: selectedTags.isNotEmpty
                          ? StudioTheme.colorPrimaryAction
                          : StudioTheme.surfaceBorder,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    minimumSize: const Size(0, 30),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onPressed: () {
                    if (controller.isOpen) {
                      controller.close();
                    } else {
                      controller.open();
                    }
                  },
                  child: Row(
                    children: [
                      Icon(
                        Icons.label_outline,
                        size: 15,
                        color: selectedTags.isNotEmpty
                            ? StudioTheme.colorPrimaryAction
                            : Colors.grey,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _buildTagFilterSummary(selectedTags),
                          key: const Key('library_tags_summary_text'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: selectedTags.isNotEmpty
                                ? FontWeight.w600
                                : FontWeight.normal,
                            color: selectedTags.isNotEmpty
                                ? Colors.white
                                : Colors.white70,
                          ),
                        ),
                      ),
                      Icon(
                        controller.isOpen
                            ? Icons.arrow_drop_up
                            : Icons.arrow_drop_down,
                        size: 18,
                        color: Colors.grey,
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          if (selectedTags.isNotEmpty) ...[
            const SizedBox(width: 8),
            TextButton.icon(
              key: const Key('library_clear_tags_button'),
              icon: const Icon(Icons.close, size: 14),
              label: const Text('Clear tags', style: TextStyle(fontSize: 11)),
              style: TextButton.styleFrom(
                foregroundColor: StudioTheme.colorPrimaryAction,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                minimumSize: const Size(0, 34),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => libraryController.clearTags(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPatchCard(BuildContext context, Patch patch) {
    final isZoom = patch.deviceFamily.isZoom6E;
    final deviceColor = isZoom
        ? StudioTheme.colorActive
        : StudioTheme.colorDeviceLine6Badge;

    final card = Container(
      key: Key('preset_card_${patch.id}'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: StudioTheme.surfaceElevated,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: StudioTheme.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Patch Name & Device Badge
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  patch.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
              ),
              Container(
                key: Key('preset_device_badge_${patch.id}'),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: deviceColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: deviceColor, width: 0.8),
                ),
                child: Text(
                  patch.deviceFamily.displayName,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: deviceColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),

          // Author / Slot count
          Text(
            '${patch.slots.length} effect blocks${patch.author != null ? ' • by ${patch.author}' : ''}',
            style: const TextStyle(fontSize: 11, color: Colors.grey),
          ),

          // Tags
          if (patch.tags.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 4,
              children: patch.tags.map((tag) {
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: StudioTheme.surface,
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: Text(
                    '#$tag',
                    style: const TextStyle(fontSize: 10, color: Colors.grey),
                  ),
                );
              }).toList(),
            ),
          ],
          const SizedBox(height: 8),

          // Actions: Write to Slot, Load, Overflow Menu (⋮)
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 6,
              children: [
                // Write to Hardware Slot
                OutlinedButton.icon(
                  key: Key('write_patch_${patch.id}_button'),
                  icon: const Icon(
                    Icons.save_alt,
                    size: 14,
                    color: StudioTheme.colorHardwareAction,
                  ),
                  label: const Text(
                    'Write to Slot',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: StudioTheme.colorHardwareAction,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: StudioTheme.colorHardwareAction),
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () => _writePatchToSlot(context, patch),
                ),

                // Load into Editor
                ElevatedButton(
                  key: Key('load_patch_${patch.id}_button'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: StudioTheme.colorPrimaryAction.withValues(alpha: 0.2),
                    foregroundColor: StudioTheme.colorPrimaryAction,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () async {
                    final confirmed = await confirmDiscardOrSaveUnsavedChanges(
                      context: context,
                      editorController: editorController,
                      libraryController: libraryController,
                      connectionController: editorController.connectionController,
                      actionDescription: 'load "${patch.name}"',
                    );
                    if (!confirmed || !context.mounted) return;
                    final switchedFamily = libraryController.loadIntoEditor(
                      patch,
                      editorController,
                    );
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          switchedFamily != null
                              ? 'Switched device view to ${switchedFamily.displayName}'
                              : 'Loaded "${patch.name}" into editor',
                        ),
                        duration: Duration(seconds: switchedFamily != null ? 2 : 1),
                      ),
                    );
                  },
                  child: const Text('Load', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                ),

                // Overflow Menu (⋮)
                PopupMenuButton<String>(
                  key: Key('preset_card_menu_${patch.id}_button'),
                  tooltip: 'More Preset Actions',
                  color: StudioTheme.surfaceElevated,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 30),
                  icon: const Icon(Icons.more_vert, size: 18, color: Colors.grey),
                  onSelected: (action) {
                    switch (action) {
                      case 'add_to_setlist':
                        _addToActiveSetlist(context, patch);
                        break;
                      case 'compare':
                        if (editorController.patch != null) {
                          PatchDiffDialog.show(
                            context,
                            baseLabel: 'Active Editor',
                            targetLabel: 'Library Preset',
                            diff: PatchDiff.compute(editorController.patch!, patch),
                          );
                        }
                        break;
                      case 'duplicate':
                        promptAndDuplicateLibraryPatch(
                          context,
                          libraryController: libraryController,
                          source: patch,
                        );
                        break;
                      case 'export':
                        _exportPatch(context, patch);
                        break;
                      case 'delete':
                        _confirmDelete(context, patch);
                        break;
                    }
                  },
                  itemBuilder: (_) => [
                    if (widget.setlistController != null)
                      PopupMenuItem<String>(
                        key: Key('add_to_setlist_${patch.id}_button'),
                        value: 'add_to_setlist',
                        child: const Row(
                          children: [
                            Icon(Icons.playlist_add, size: 17, color: StudioTheme.colorActive),
                            SizedBox(width: 10),
                            Text('Add to Setlist'),
                          ],
                        ),
                      ),
                    if (editorController.patch != null)
                      PopupMenuItem<String>(
                        key: Key('compare_patch_${patch.id}_button'),
                        value: 'compare',
                        child: const Row(
                          children: [
                            Icon(Icons.compare_arrows, size: 17, color: Colors.grey),
                            SizedBox(width: 10),
                            Text('Compare with Editor'),
                          ],
                        ),
                      ),
                    PopupMenuItem<String>(
                      key: Key('duplicate_patch_${patch.id}_button'),
                      value: 'duplicate',
                      child: const Row(
                        children: [
                          Icon(Icons.copy, size: 17, color: Colors.grey),
                          SizedBox(width: 10),
                          Text('Duplicate Preset...'),
                        ],
                      ),
                    ),
                    PopupMenuItem<String>(
                      key: Key('export_patch_${patch.id}_button'),
                      value: 'export',
                      child: const Row(
                        children: [
                          Icon(Icons.file_upload_outlined, size: 17, color: Colors.grey),
                          SizedBox(width: 10),
                          Text('Export...'),
                        ],
                      ),
                    ),
                    const PopupMenuDivider(),
                    PopupMenuItem<String>(
                      key: Key('delete_patch_${patch.id}_button'),
                      value: 'delete',
                      child: const Row(
                        children: [
                          Icon(Icons.delete_outline, size: 17, color: StudioTheme.colorDestructive),
                          SizedBox(width: 10),
                          Text('Delete Preset', style: TextStyle(color: StudioTheme.colorDestructive)),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );

    return buildAdaptiveDraggable<LibraryPatchDragPayload>(
      context,
      data: LibraryPatchDragPayload(patch),
      feedback: buildPresetDragFeedback(
        patch.name,
        patch.deviceFamily.displayName,
      ),
      childWhenDragging: Opacity(opacity: 0.45, child: card),
      child: card,
    );
  }

  Future<void> _addToActiveSetlist(BuildContext context, Patch patch) async {
    final setlistCtrl = widget.setlistController;
    if (setlistCtrl == null) return;
    var active = setlistCtrl.activeSetlist;
    active ??= await setlistCtrl.createSetlist('Gig Setlist');
    await setlistCtrl.addPatchToSetlist(active.id, patch);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Added "${patch.name}" to ${active.name}'),
          duration: const Duration(seconds: 1),
        ),
      );
    }
  }

  Future<void> _showImportDialog(BuildContext context) async {
    await showDialog<bool>(
      context: context,
      builder: (_) => PatchImportDialog(
        libraryController: libraryController,
        editorController: editorController,
      ),
    );
  }

  Future<void> _exportPatch(BuildContext context, Patch patch) async {
    await showDialog<bool>(
      context: context,
      builder: (_) => PatchExportDialog.patch(
        libraryController: libraryController,
        patch: patch,
      ),
    );
  }

  Future<void> _writePatchToSlot(BuildContext context, Patch patch) async {
    final connection = editorController.connectionController;
    final targetFamily = connection.activeFamily;
    if (targetFamily != DeviceFamily.unknown && patch.deviceFamily != targetFamily) {
      if (patch.deviceFamily != DeviceFamily.unknown &&
          !patch.deviceFamily.isSameGeneration(targetFamily)) {
        editorController.reportCrossGenerationWriteError(
          patchDevice: patch.deviceFamily,
          targetDevice: targetFamily,
        );
        await showGenerationIncompatibleDialog(
          context,
          patch: patch,
          targetFamily: targetFamily,
        );
        return;
      }
      final proceed = await confirmDeviceMismatchDrop(
        context,
        patch: patch,
        targetFamily: targetFamily,
      );
      if (!proceed || !context.mounted) return;
    }

    await showDialog<bool>(
      context: context,
      builder: (_) => WriteToSlotDialog(
        editorController: editorController,
        connectionController: connection,
        patchOverride: patch,
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, Patch patch) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: StudioTheme.surfaceElevated,
          title: const Text('Delete Preset?'),
          content: Text('Are you sure you want to delete "${patch.name}"?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: TextButton.styleFrom(foregroundColor: StudioTheme.colorDestructive),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (confirm == true) {
      await libraryController.deletePatch(patch.id);
    }
  }
}
