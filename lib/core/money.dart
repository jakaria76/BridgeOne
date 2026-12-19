/// "৳ 1,250.00".
String taka(double v) {
  final fixed = v.abs().toStringAsFixed(2);
  final whole = fixed.split('.').first, cents = fixed.split('.').last;
  final grouped = whole.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  return '${v < 0 ? '-' : ''}৳ $grouped.$cents';
}
