enum UserRole { admin, brand, retailer, partner, rider, customer }

/// Approval status. ASSUMPTION: the database status names are not in the
/// files I received (demandly_database.sql / openapi.yaml). Unknown values are
/// treated as pending so the app never grants access by mistake.
enum UserStatus { pending, approved, suspended }

class AppUser {
  const AppUser({
    required this.id,
    required this.phone,
    this.email,
    required this.name,
    required this.role,
    required this.language,
    required this.status,
  });

  final String id;
  final String phone;
  final String? email;
  final String name;
  final UserRole role;
  final String language;
  final UserStatus status;

  bool get isApproved => status == UserStatus.approved;

  factory AppUser.fromJson(Map<String, dynamic> json) {
    return AppUser(
      id: (json['id'] ?? '').toString(),
      phone: (json['phone'] ?? '').toString(),
      email: json['email']?.toString(),
      name: (json['name'] ?? '').toString(),
      role: UserRole.values.firstWhere(
        (r) => r.name == json['role'],
        orElse: () => UserRole.customer,
      ),
      language: (json['language'] ?? 'en').toString(),
      status: UserStatus.values.firstWhere(
        (s) => s.name == json['status'],
        orElse: () => UserStatus.pending,
      ),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'phone': phone,
        'email': email,
        'name': name,
        'role': role.name,
        'language': language,
        'status': status.name,
      };
}
