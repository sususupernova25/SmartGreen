import 'package:flutter/material.dart';
import '../models/greenhouse_models.dart';
import '../services/greenhouse_service.dart';
import '../theme/app_colors.dart';

/// Alert Detail Screen (matches SmartGreen Figma Alert Detail view)
class AlertDetailScreen extends StatelessWidget {
  final AlertNotice alert;

  const AlertDetailScreen({super.key, required this.alert});

  @override
  Widget build(BuildContext context) {
    final GreenhouseService service = GreenhouseService();
    final bool isCritical = alert.type == 'critical';

    return Scaffold(
      backgroundColor: AppColors.creamBackground,
      appBar: AppBar(
        backgroundColor: AppColors.creamBackground,
        elevation: 0,
        title: const Text(
          'Alert Details',
          style: TextStyle(
            color: AppColors.textDark,
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: isCritical ? AppColors.criticalBackground : Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: isCritical
                    ? AppColors.criticalText.withOpacity(0.35)
                    : Colors.black12,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      isCritical ? Icons.error_outline : Icons.warning_amber,
                      color: isCritical
                          ? AppColors.criticalText
                          : AppColors.warningText,
                      size: 32,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        alert.title,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: isCritical
                              ? AppColors.criticalText
                              : AppColors.textDark,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  alert.message,
                  style: const TextStyle(
                    fontSize: 14,
                    color: AppColors.textDark,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 8),
                _buildMetaRow('Severity', alert.type.toUpperCase()),
                _buildMetaRow('Measured Value', alert.value.toStringAsFixed(1)),
                _buildMetaRow(
                    'Timestamp', alert.createdAt.toLocal().toString().substring(0, 16)),
                _buildMetaRow('Greenhouse', 'Atyrau Dacha Greenhouse (smartgreen_1)'),
              ],
            ),
          ),

          const SizedBox(height: 24),

          ElevatedButton.icon(
            onPressed: () {
              final deviceId = isCritical ? 'ventilation' : 'irrigation';
              service.toggleDevice(deviceId, true);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    isCritical
                        ? '💨 Roof vents opened! Cooling greenhouse...'
                        : '💧 Irrigation pump started for dry bed!',
                  ),
                  backgroundColor: AppColors.primaryGreen,
                ),
              );
            },
            icon: Icon(isCritical ? Icons.air : Icons.water_drop,
                color: Colors.white),
            label: Text(
              isCritical ? 'Open Roof Vents Now' : 'Start Irrigation Now',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor:
                  isCritical ? AppColors.criticalText : AppColors.primaryGreen,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetaRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
          Text(value,
              style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: AppColors.textDark)),
        ],
      ),
    );
  }
}
