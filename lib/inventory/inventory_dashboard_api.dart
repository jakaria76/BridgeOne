import '../core/database.dart';
import '../sales/sales_access.dart';
import '../sales/sales_pricing.dart' show salesDay;

/// What each stock ledger movement is called, as on the ERP's inventory screens.
const stockSourceLabels = {
  'OPENING': 'Opening Balance',
  'ADJUSTMENT': 'Stock Adjustment',
  'SALES_DELIVERY': 'Sales Delivery',
  'SALES_RETURN': 'Sales Return',
  'PRODUCTION_CONSUMPTION': 'Issue for Production',
  'PRODUCTION_OUTPUT': 'Receive from Production',
  'PURCHASE_RECEIPT': 'Purchase',
  'PURCHASE_RETURN': 'Purchase Return',
  'TRANSFER_OUT': 'Transfer Out',
  'TRANSFER_IN': 'Transfer In',
  'STORE_ISSUE': 'Store Issue',
  'CONVERSION_OUT': 'Conversion Out',
  'CONVERSION_IN': 'Conversion In',
  'POS_SALE': 'POS Sale',
  'POS_RETURN': 'POS Void',
};

double _r2(double v) => (v * 100).roundToDouble() / 100;

/// The stock value that moved in and out on one day, for one category, item type and source.
class StockMove {
  const StockMove({required this.day, required this.category, required this.type, required this.source, required this.inValue, required this.outValue});

  /// "2026-12-01"; null for everything before the period.
  final String? day;
  final String category, type, source;

  /// Both positive.
  final double inValue, outValue;
  double get net => inValue - outValue;
}

/// The dashboard's figures, worked out as the ERP's inventoryOverview
/// (features/inventory/server/overview.service.ts) does.
class InventoryDashboard {
  InventoryDashboard({required this.from, required this.to, required this.moves});
  final DateTime from, to;
  final List<StockMove> moves;

  late final double opening = _r2(_sum(moves.where((m) => m.day == null), (m) => m.net));
  late final double inflow = _r2(_sum(moves.where((m) => m.day != null), (m) => m.inValue));
  late final double outflow = _r2(_sum(moves.where((m) => m.day != null), (m) => m.outValue));

  /// Stock value at the end of the period: opening + in − out.
  late final double closing = _r2(_sum(moves, (m) => m.net));

  /// Closing value by item type, largest first; only types with stock, as the ERP.
  late final List<({String name, double value})> valuation = [
    for (final e in _by(moves, (m) => m.type).entries)
      if (e.value > 0) (name: e.key, value: _r2(e.value)),
  ]..sort((a, b) => b.value.compareTo(a.value));

  late final double totalValuation = _r2(_by(moves, (m) => m.type).values.where((v) => v > 0).fold(0.0, (s, v) => s + v));

  /// The five largest kinds of movement of the period, whichever their direction.
  late final List<({String name, double amount})> transactions = ([
    for (final e in _by(moves.where((m) => m.day != null), (m) => m.source).entries) (name: stockSourceLabels[e.key] ?? e.key, amount: _r2(e.value)),
  ]..sort((a, b) => b.amount.abs().compareTo(a.amount.abs()))).take(5).toList();

  late final List<String> categories = {for (final m in moves) m.category}.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

  /// For each day of the period, how many days the [category]'s stock lasts at the period's
  /// average daily outflow. Empty when nothing of it went out.
  List<({DateTime day, int days})> coverage(String category) {
    final own = moves.where((m) => m.category == category).toList();
    final length = DateTime.utc(to.year, to.month, to.day).difference(DateTime.utc(from.year, from.month, from.day)).inDays + 1;
    final average = _sum(own.where((m) => m.day != null), (m) => m.outValue) / length;
    if (average <= 0) return const [];
    final net = _by(own.where((m) => m.day != null), (m) => m.day!);
    var running = _sum(own.where((m) => m.day == null), (m) => m.net);
    final out = <({DateTime day, int days})>[];
    for (var i = 0; i < length; i++) {
      final day = DateTime(from.year, from.month, from.day + i);
      running += net[salesDay(day)] ?? 0;
      final days = (running / average).round();
      out.add((day: day, days: days < 0 ? 0 : days));
    }
    return out;
  }

  static double _sum(Iterable<StockMove> rows, double Function(StockMove m) of) => rows.fold(0, (s, m) => s + of(m));

  static Map<String, double> _by(Iterable<StockMove> rows, String Function(StockMove m) key) {
    final out = <String, double>{};
    for (final m in rows) {
      out[key(m)] = (out[key(m)] ?? 0) + m.net;
    }
    return out;
  }
}

/// Inventory › Inventory Dashboard, from the ERP's stock ledger (stock_entries) of the active
/// business unit. Value = quantity × the item's purchase price (its sales rate when it has none).
class InventoryDashboardApi {
  InventoryDashboardApi(this.db, {required this.userId, Query? query, this.now}) : _access = SalesAccess(db, userId: userId, query: query);
  final Database db;
  final String userId;
  final SalesAccess _access;
  final DateTime? now;

  DateTime get today {
    final n = now ?? DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  Future<SalesScope> scope() => _access.scope(page: '/inventory', title: 'Inventory Dashboard', module: 'inventory', moduleName: 'Inventory');

  Future<InventoryDashboard> load(SalesScope scope, {required DateTime from, required DateTime to}) => SalesAccess.guard(() async {
    if (to.isBefore(from)) throw SalesException('From Date must be on or before To Date.');
    final rows = await _access.q(
      '''
      SELECT CASE WHEN m.day < @from::date THEN NULL ELSE m.day::text END AS day, m.category, m.type, m.source,
             coalesce(sum(m.v) FILTER (WHERE m.v > 0), 0)::float8 AS "in", coalesce(-sum(m.v) FILTER (WHERE m.v < 0), 0)::float8 AS "out"
        FROM (SELECT s."postingDate" AS day, coalesce(c.name, 'Uncategorised') AS category, coalesce(nullif(i."itemType", ''), 'Other') AS type, s.source::text AS source,
                     s.qty * coalesce(i."purchasePrice", i."salesRate", 0) AS v
                FROM stock_entries s JOIN items i ON i.id = s."itemId" LEFT JOIN item_categories c ON c.id = i."categoryId"
               WHERE s."businessUnitId" = @unit::uuid AND s."postingDate" <= @to::date) m
       GROUP BY 1, 2, 3, 4''',
      {'unit': scope.unit.id, 'from': salesDay(from), 'to': salesDay(to)},
    );
    return InventoryDashboard(
      from: from,
      to: to,
      moves: [
        for (final r in rows)
          StockMove(
            day: r['day'] as String?,
            category: r['category'] as String,
            type: r['type'] as String,
            source: r['source'] as String,
            inValue: (r['in'] as num).toDouble(),
            outValue: (r['out'] as num).toDouble(),
          ),
      ],
    );
  });
}
