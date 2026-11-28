import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/widgets/app_widgets.dart';
import '../data/dashboard_repository.dart';
import 'dashboard_widgets.dart';

class ExpenseCategoryChart extends StatelessWidget {
  const ExpenseCategoryChart(this.breakdown, {super.key});
  final ExpenseBreakdown breakdown;

  @override
  Widget build(BuildContext context) {
    if (breakdown.total == BigInt.zero) {
      return const Text('No expenses in this month.');
    }
    final top = breakdown.categories.take(5);
    final remaining = breakdown.categories.skip(5);
    final other = remaining.fold(
      BigInt.zero,
      (total, category) => total + category.amount,
    );
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FinanceAmount('Total expenses', breakdown.total, AppColors.text),
          for (final category in top) _category(category),
          if (other > BigInt.zero) ...[
            _segment('Other categories', other, AppColors.muted),
            ExpansionTile(
              title: const Text('See all remaining categories'),
              children: [for (final category in remaining) _category(category)],
            ),
          ],
        ],
      ),
    );
  }

  Widget _category(CategoryExpense category) {
    final hex = category.color;
    final value = hex == null
        ? null
        : int.tryParse(hex.replaceFirst('#', ''), radix: 16);
    final color = value == null ? AppColors.error : Color(0xFF000000 | value);
    final name = category.active
        ? category.name
        : '${category.name} (archived)';
    return _segment(name, category.amount, color, count: category.count);
  }

  Widget _segment(String label, BigInt amount, Color color, {int? count}) {
    final percentage =
        ((amount * BigInt.from(1000)) ~/ breakdown.total).toInt() / 10;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FinanceAmount(label, amount, AppColors.text),
          Text(
            '${percentage.toStringAsFixed(1)}%${count == null ? '' : ' · $count records'}',
          ),
          FinanceBar(amount, breakdown.total, color),
        ],
      ),
    );
  }
}
