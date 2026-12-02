class CategoryModel {
  final int? id;
  final String name;
  final String icon;
  final String color;
  final bool isDefault;
  final bool isFavorite; // Added for the Top 3 feature for notification selection
  final double? monthlyLimit;
  final bool budgetEnabled;
  final String budgetAlertState; // 'NONE', 'REACHED', 'EXCEEDED'
  final String? budgetAlertMonth; // Format: 'YYYY-MM'
  final DateTime createdAt;
  final DateTime updatedAt;

  CategoryModel({
    this.id,
    required this.name,
    required this.icon,
    required this.color,
    this.isDefault = false,
    this.isFavorite = false,
    this.monthlyLimit,
    this.budgetEnabled = false,
    this.budgetAlertState = 'NONE',
    this.budgetAlertMonth,
    DateTime? createdAt,
    DateTime? updatedAt,
  })  : createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now();

  bool get hasBudget => budgetEnabled && monthlyLimit != null && monthlyLimit! > 0;

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'icon': icon,
      'color': color,
      'is_default': isDefault ? 1 : 0,
      'is_favorite': isFavorite ? 1 : 0,
      'monthly_limit': monthlyLimit,
      'budget_enabled': budgetEnabled ? 1 : 0,
      'budget_alert_state': budgetAlertState,
      'budget_alert_month': budgetAlertMonth,
      'created_at': createdAt.toIso8601String(),
      'updated_at': DateTime.now().toIso8601String(),
    };
  }

  factory CategoryModel.fromMap(Map<String, dynamic> map) {
    return CategoryModel(
      id: map['id'],
      name: map['name'],
      icon: map['icon'],
      color: map['color'],
      isDefault: map['is_default'] == 1,
      isFavorite: map['is_favorite'] == 1,
      monthlyLimit: map['monthly_limit'] != null ? (map['monthly_limit'] as num).toDouble() : null,
      budgetEnabled: map['budget_enabled'] == 1,
      budgetAlertState: map['budget_alert_state']?.toString() ?? 'NONE',
      budgetAlertMonth: map['budget_alert_month']?.toString(),
      createdAt: map['created_at'] != null
          ? (DateTime.tryParse(map['created_at'].toString()) ?? DateTime.now())
          : DateTime.now(),
      updatedAt: map['updated_at'] != null
          ? (DateTime.tryParse(map['updated_at'].toString()) ?? DateTime.now())
          : DateTime.now(),
    );
  }

  CategoryModel copyWith({
    int? id,
    String? name,
    String? icon,
    String? color,
    bool? isDefault,
    bool? isFavorite,
    double? monthlyLimit,
    bool clearMonthlyLimit = false,
    bool? budgetEnabled,
    String? budgetAlertState,
    String? budgetAlertMonth,
    bool clearBudgetAlertMonth = false,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return CategoryModel(
      id: id ?? this.id,
      name: name ?? this.name,
      icon: icon ?? this.icon,
      color: color ?? this.color,
      isDefault: isDefault ?? this.isDefault,
      isFavorite: isFavorite ?? this.isFavorite,
      monthlyLimit: clearMonthlyLimit ? null : (monthlyLimit ?? this.monthlyLimit),
      budgetEnabled: budgetEnabled ?? this.budgetEnabled,
      budgetAlertState: budgetAlertState ?? this.budgetAlertState,
      budgetAlertMonth: clearBudgetAlertMonth ? null : (budgetAlertMonth ?? this.budgetAlertMonth),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}
