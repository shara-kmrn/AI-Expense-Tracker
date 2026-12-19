import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/network/api_client.dart';
import '../analytics/analysis_filters.dart';
import '../auth/presentation/auth_controller.dart';
import '../incomes/data/income_repository.dart' show calendarDate;

const reportFiles = MethodChannel('expense_tracker/report_files');

enum ReportFormat {
  pdf('Financial summary · PDF', 'application/pdf', Endpoint.reportPdf),
  csv('Transaction details · CSV', 'text/csv', Endpoint.reportCsv);

  const ReportFormat(this.label, this.mime, this.endpoint);
  final String label, mime;
  final Endpoint endpoint;
}

class ReportsPage extends StatefulWidget {
  const ReportsPage(this.auth, {super.key});
  final AuthController auth;

  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  DateTimeRange _range = initialAnalysisRange();
  ReportFormat _format = ReportFormat.pdf;
  Map<String, String> _filters = const {};
  bool _busy = false;
  String? _message;

  Future<void> _export() async {
    if (_busy) return;
    final owner = widget.auth.user?.id;
    final session = widget.auth.sessionGeneration;
    final format = _format;
    final dates = rangeQuery(_range);
    final query = {...dates, ..._filters};
    final name =
        "expense-tracker-${dates['start_date']}-${dates['end_date']}.${format.name}";
    bool current() =>
        mounted &&
        owner != null &&
        widget.auth.user?.id == owner &&
        widget.auth.sessionGeneration == session &&
        widget.auth.stage == AuthStage.signedIn;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Export private data?'),
          content: const Text(
            'The file contains private financial information. Choose where to save it on your device.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Continue'),
            ),
          ],
        ),
      );
      if (!current() || confirmed != true) return;
      final bytes = await widget.auth.authenticatedRead(
        (token) => widget.auth.repository.client.download(
          format.endpoint,
          bearer: token,
          query: query,
        ),
      );
      if (!current()) return;
      final selection = await reportFiles.invokeMethod<String>('choose', {
        'name': name,
        'mime': format.mime,
      });
      if (!current() || selection == null) return;
      await reportFiles.invokeMethod<void>('write', {
        'selection': selection,
        'bytes': bytes,
      });
      if (current()) _message = 'Report saved.';
    } on MissingPluginException {
      if (current()) {
        _message = 'Saving reports is available in the Android app.';
      }
    } catch (error) {
      if (current()) {
        _message = error is ApiFailure
            ? error.message
            : 'Could not save report. Try exporting again.';
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Export data')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        DropdownButtonFormField<ReportFormat>(
          initialValue: _format,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Report and file format',
          ),
          items: [
            for (final format in ReportFormat.values)
              DropdownMenuItem(
                value: format,
                child: Text(format.label, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: _busy
              ? null
              : (value) {
                  if (value != null) {
                    setState(() {
                      _format = value;
                      _message = null;
                    });
                  }
                },
        ),
        TextButton.icon(
          icon: const Icon(Icons.date_range),
          label: Text(
            '${calendarDate(_range.start)} to ${calendarDate(_range.end)}',
          ),
          onPressed: _busy
              ? null
              : () async {
                  final result = await pickAnalysisRange(context, _range);
                  if (mounted && result != null) {
                    setState(() {
                      _range = result;
                      _message = null;
                    });
                  }
                },
        ),
        IgnorePointer(
          ignoring: _busy,
          child: AnalysisFilters(widget.auth, (value) {
            setState(() {
              _filters = value;
              _message = null;
            });
          }),
        ),
        const SizedBox(height: 16),
        Text(
          _format == ReportFormat.pdf
              ? 'Includes cash-flow totals, category totals, and up to 500 matching transactions.'
              : 'Includes up to 5,000 matching income and expense transactions. Amounts are in LKR.',
        ),
        const SizedBox(height: 8),
        const Text(
          'Exports are limited to 366 days. Your saved file contains private financial information.',
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _busy ? null : _export,
          icon: const Icon(Icons.download),
          label: const Text('Generate and save report'),
        ),
        if (_busy)
          const LinearProgressIndicator(semanticsLabel: 'Export in progress'),
        if (_message case final message?)
          Semantics(liveRegion: true, child: Text(message)),
      ],
    ),
  );
}
