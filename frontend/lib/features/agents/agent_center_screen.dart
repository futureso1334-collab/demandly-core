import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/providers.dart';

class AgentCenterScreen extends ConsumerStatefulWidget {
  const AgentCenterScreen({super.key});

  @override
  ConsumerState<AgentCenterScreen> createState() => _AgentCenterScreenState();
}

class _AgentCenterScreenState extends ConsumerState<AgentCenterScreen> {
  bool _loading = true;
  String? _error;
  String? _running;
  List<String> _agents = const [];
  Map<String, dynamic>? _result;
  String? _resultAgent;

  static const _titles = <String, String>{
    'sales-insights': 'Sales Insights',
    'stock-advisor': 'Stock Advisor',
    'retailer-support': 'Retailer Support',
    'report-agent': 'Business Reports',
  };
  static const _descriptions = <String, String>{
    'sales-insights': 'Analyse recorded sales, top products and daily performance.',
    'stock-advisor': 'Review current stock, recent sales velocity and expiry risk.',
    'retailer-support': 'Review your actual orders and settlement records.',
    'report-agent': 'Generate a report from verified sales and stock records.',
  };

  @override
  void initState() {
    super.initState();
    _loadAgents();
  }

  Future<void> _loadAgents() async {
    setState(() { _loading = true; _error = null; });
    try {
      final response = await ref.read(apiClientProvider).get('/agents');
      final raw = response['agents'];
      if (raw is! List) throw const ApiException('INVALID_RESPONSE', 'The server returned an invalid agent list.');
      if (!mounted) return;
      setState(() => _agents = raw.map((e) => e.toString()).where(_titles.containsKey).toList());
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e is ApiException ? e.message : 'Unable to load Agents.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _run(String agent) async {
    final path = switch (agent) {
      'sales-insights' => '/agents/sales-insights',
      'stock-advisor' => '/agents/stock-advisor',
      'retailer-support' => '/agents/retailer-support',
      'report-agent' => '/agents/report',
      _ => null,
    };
    if (path == null) return;
    setState(() { _running = agent; _result = null; _resultAgent = agent; });
    try {
      final body = switch (agent) {
        'sales-insights' => <String, dynamic>{'days': 30},
        'stock-advisor' => <String, dynamic>{'target_days': 14},
        'retailer-support' => <String, dynamic>{'limit': 10},
        'report-agent' => <String, dynamic>{'period': 'daily'},
        _ => <String, dynamic>{},
      };
      final result = await ref.read(apiClientProvider).post(path, body: body);
      if (!mounted) return;
      setState(() => _result = result);
    } catch (e) {
      if (!mounted) return;
      final message = e is ApiException ? e.message : 'Agent request failed.';
      setState(() => _result = <String, dynamic>{'request_error': message});
    } finally {
      if (mounted) setState(() => _running = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return Scaffold(
      appBar: AppBar(
        title: const Text('Demandly AI Agents'),
        actions: [IconButton(onPressed: _loadAgents, icon: const Icon(Icons.refresh), tooltip: 'Refresh agents')],
      ),
      body: RefreshIndicator(
        onRefresh: _loadAgents,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('Live business data only', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text('Each run reads your permitted Demandly records and requests an OpenAI analysis. If data or the AI service is unavailable, the app shows that result instead of inventing an answer.', style: theme.textTheme.bodySmall),
            if (_error != null) ...[
              const SizedBox(height: 12),
              _MessageCard(message: _error!, isError: true),
            ],
            if (_agents.isEmpty && _error == null) ...[
              const SizedBox(height: 16),
              const _MessageCard(message: 'No Agents are enabled for this account role.', isError: false),
            ],
            const SizedBox(height: 12),
            for (final agent in _agents)
              Card(
                child: ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.auto_awesome)),
                  title: Text(_titles[agent] ?? agent),
                  subtitle: Text(_descriptions[agent] ?? ''),
                  trailing: _running == agent
                      ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                      : FilledButton(onPressed: _running == null ? () => _run(agent) : null, child: const Text('Run')),
                  isThreeLine: true,
                ),
              ),
            if (_resultAgent != null && _result != null) ...[
              const SizedBox(height: 16),
              Text(_titles[_resultAgent] ?? 'Agent result', style: theme.textTheme.titleLarge),
              const SizedBox(height: 8),
              _AgentResult(result: _result!),
            ],
          ],
        ),
      ),
    );
  }
}

class _AgentResult extends StatelessWidget {
  const _AgentResult({required this.result});
  final Map<String, dynamic> result;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = result['request_error'];
    final answer = result['answer']?.toString();
    final ai = result['ai_analysis'] is Map ? Map<String, dynamic>.from(result['ai_analysis'] as Map) : null;
    final points = result['data_points'] is Map ? Map<String, dynamic>.from(result['data_points'] as Map) : <String, dynamic>{};
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (error != null) Text(error.toString(), style: TextStyle(color: theme.colorScheme.error)),
          if (result['has_data'] == false) const Text('No matching business records were found for this request.'),
          if (answer != null && answer.isNotEmpty) Text(answer, style: theme.textTheme.bodyLarge),
          if (ai != null) ...[
            const SizedBox(height: 12),
            Text('AI model: ${ai['model'] ?? 'OpenAI'}', style: theme.textTheme.labelSmall),
            Text('Generated: ${ai['generated_at'] ?? '—'}', style: theme.textTheme.labelSmall),
          ],
          if (points.isNotEmpty) ...[
            const Divider(height: 24),
            Text('Database results', style: theme.textTheme.titleSmall),
            for (final entry in points.entries)
              Padding(padding: const EdgeInsets.only(top: 5), child: Text('${_humanize(entry.key)}: ${entry.value}')),
          ],
          if (result['has_data'] == true && ai == null && error == null)
            const Padding(padding: EdgeInsets.only(top: 8), child: Text('Records were found, but no AI analysis was returned.')),
          const SizedBox(height: 10),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('View returned database evidence'),
            children: [
              Align(alignment: Alignment.centerLeft, child: SelectableText(const JsonEncoder.withIndent('  ').convert(result), style: theme.textTheme.bodySmall)),
            ],
          ),
        ]),
      ),
    );
  }

  String _humanize(String value) => value.replaceAll('_', ' ').replaceFirstMapped(RegExp(r'^[a-z]'), (m) => m[0]!.toUpperCase());
}

class _MessageCard extends StatelessWidget {
  const _MessageCard({required this.message, required this.isError});
  final String message;
  final bool isError;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Text(message, style: TextStyle(color: isError ? Theme.of(context).colorScheme.error : null)),
    ),
  );
}
