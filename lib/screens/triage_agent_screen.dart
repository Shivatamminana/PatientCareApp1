import 'package:flutter/material.dart';
import '../agents/gemini_risk_triage_agent.dart';
import '../agents/agent_decision.dart';
import '../models/vital_snapshot.dart';

class TriageAgentScreen extends StatefulWidget {
  const TriageAgentScreen({Key? key}) : super(key: key);

  @override
  State<TriageAgentScreen> createState() => _TriageAgentScreenState();
}

class _TriageAgentScreenState extends State<TriageAgentScreen> {
  AgentDecision? _currentDecision;
  List<VitalSnapshot> _history = [];

  @override
  void initState() {
    super.initState();
    _history = GeminiRiskTriageAgent.getHistory();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[50],
      appBar: AppBar(
        title: const Text('🧠 AI Risk Triage Agent'),
        backgroundColor: Colors.indigo,
        elevation: 0,
      ),
      body: _history.isEmpty
          ? _buildNoDataView()
          : SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(),
                  const SizedBox(height: 16),
                  _buildRiskCard(),
                  const SizedBox(height: 16),
                  _buildVitalsCard(),
                  const SizedBox(height: 16),
                  _buildExplanationCard(),
                  const SizedBox(height: 16),
                  _buildHistoryCard(),
                  const SizedBox(height: 16),
                ],
              ),
            ),
    );
  }

  Widget _buildNoDataView() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.psychology_outlined, size: 80, color: Colors.grey[400]),
          const SizedBox(height: 16),
          Text(
            'No vital readings yet',
            style: TextStyle(fontSize: 18, color: Colors.grey[600]),
          ),
          const SizedBox(height: 8),
          Text(
            'Agent will start monitoring once vitals are recorded',
            style: TextStyle(fontSize: 14, color: Colors.grey[500]),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [Colors.indigo, Colors.indigo.shade700],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.psychology, color: Colors.white, size: 32),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    Text(
                      'Gemini AI Agent',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      'Autonomous health risk analysis',
                      style: TextStyle(color: Colors.white70, fontSize: 14),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildRiskCard() {
    if (_currentDecision == null) return const SizedBox.shrink();

    final decision = _currentDecision!;
    final riskPercent = (decision.riskProbability * 100).toStringAsFixed(0);

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      elevation: 4,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  decision.state.emoji,
                  style: const TextStyle(fontSize: 32),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        decision.state.displayName,
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          color: decision.state.color,
                        ),
                      ),
                      Text(
                        'Risk: $riskPercent%',
                        style: TextStyle(
                          fontSize: 16,
                          color: Colors.grey[700],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(height: 24),
            _buildInfoRow(
              'Deterioration Score',
              '${decision.deteriorationScore}/5',
              Icons.trending_up,
            ),
            const SizedBox(height: 8),
            _buildInfoRow(
              'Alert Status',
              decision.alertStatus,
              decision.shouldAlert
                  ? Icons.notifications_active
                  : Icons.check_circle,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoRow(String label, String value, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 20, color: Colors.grey[600]),
        const SizedBox(width: 8),
        Text(
          '$label: ',
          style: TextStyle(fontSize: 14, color: Colors.grey[600]),
        ),
        Text(
          value,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
        ),
      ],
    );
  }

  Widget _buildVitalsCard() {
    if (_history.isEmpty) return const SizedBox.shrink();

    final latest = _history.last;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Latest Vitals',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            _buildVitalRow('Heart Rate', '${latest.heartRate.toInt()} bpm',
                _getTrendIcon(_history.map((s) => s.heartRate).toList())),
            _buildVitalRow(
                'Blood Pressure',
                '${latest.systolicBP.toInt()}/${latest.diastolicBP.toInt()} mmHg',
                _getTrendIcon(_history.map((s) => s.systolicBP).toList())),
            _buildVitalRow('Blood Sugar', '${latest.bloodSugar.toInt()} mg/dL',
                _getTrendIcon(_history.map((s) => s.bloodSugar).toList())),
            _buildVitalRow('SpO₂', '${latest.spo2.toInt()}%',
                _getTrendIcon(_history.map((s) => s.spo2).toList())),
            _buildVitalRow(
                'Temperature',
                '${latest.temperature.toStringAsFixed(1)}°F',
                _getTrendIcon(_history.map((s) => s.temperature).toList())),
          ],
        ),
      ),
    );
  }

  String _getTrendIcon(List<double> values) {
    if (values.length < 3) return '➡️';

    final trend = VitalTrendAnalyzer.analyzeTrend(values);
    switch (trend) {
      case TrendDirection.rising:
        return '📈';
      case TrendDirection.falling:
        return '📉';
      case TrendDirection.stable:
        return '➡️';
    }
  }

  Widget _buildVitalRow(String label, String value, String trend) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(color: Colors.grey[700])),
          Row(
            children: [
              Text(value, style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(width: 8),
              Text(trend, style: const TextStyle(fontSize: 16)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildExplanationCard() {
    if (_currentDecision == null) return const SizedBox.shrink();

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      elevation: 2,
      color: Colors.blue[50],
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: const [
                Icon(Icons.lightbulb_outline, color: Colors.blue),
                SizedBox(width: 8),
                Text(
                  '🧠 Gemini AI Insight',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              _currentDecision!.explanation,
              style:
                  TextStyle(fontSize: 14, color: Colors.grey[800], height: 1.5),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHistoryCard() {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      elevation: 2,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Agent Memory',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              '${_history.length}/3 snapshots stored',
              style: TextStyle(color: Colors.grey[600]),
            ),
          ],
        ),
      ),
    );
  }
}
