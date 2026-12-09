import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/providers/app_providers.dart';
import '../../../core/providers/auth_providers.dart';
import '../../../core/services/auth_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/liturgical_colors.dart';
import '../../admin/data/admin_providers.dart';
import '../../admin/models/admin_models.dart';
import '../../admin/presentation/admin_panel_screen.dart';
import '../../auth/presentation/auth_screen.dart';
import '../../collaboration/models/collaboration_config.dart';
import '../../collaboration/presentation/about_verbum_screen.dart';
import '../../collaboration/presentation/collaboration_screen.dart';
import '../../legal/presentation/my_communications_screen.dart';
import 'my_notes_screen.dart';
import 'organize_relicario_screen.dart';
import '../../forum/presentation/forum_screen.dart';
import '../models/user_profile.dart';

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileAsync = ref.watch(userProfileProvider);
    final statsAsync = ref.watch(readingStatsProvider);
    final isCustodio = ref.watch(isCustodioProvider);
    final adminRole = ref.watch(adminRoleProvider).asData?.value ?? AdminRole.none;
    final isAuthenticated = ref.watch(authStateProvider).asData?.value != null;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final avatarEmojis = ['✝️', '🕊️', '📖', '🕯️', '⛪', '🌾', '🐟', '👑'];

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          tooltip: 'Volver a Inicio',
          onPressed: () {
            if (Navigator.of(context).canPop()) {
              Navigator.of(context).pop();
            } else {
              ref.read(homeTabIndexProvider.notifier).setTab(0);
            }
          },
        ),
        title: const Text('Mi Perfil Devocional'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ENCABEZADO DEL PERFIL
            profileAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Text('Error: $e'),
              data: (profile) {
                return Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        AppTheme.primaryGold.withValues(alpha: 0.18),
                        LiturgicalColors.verde.withValues(alpha: 0.08),
                      ],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: AppTheme.primaryGold.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    children: [
                      // Avatar táctil para cambiar emoji
                      InkWell(
                        onTap: () => _showAvatarPicker(context, ref, profile, avatarEmojis),
                        borderRadius: BorderRadius.circular(30),
                        child: Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: isDark ? 0.1 : 0.8),
                            shape: BoxShape.circle,
                            border: Border.all(color: AppTheme.primaryGold, width: 2),
                          ),
                          alignment: Alignment.center,
                          child: Text(profile.avatar, style: const TextStyle(fontSize: 32)),
                        ),
                      ),
                      const SizedBox(width: 16),

                      // Datos de usuario
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  profile.nombre,
                                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined, size: 18),
                                  onPressed: () => _showEditNameDialog(context, ref, profile),
                                ),
                              ],
                            ),
                            Text(
                              'En Verbum desde ${profile.fechaCreacion.day}/${profile.fechaCreacion.month}/${profile.fechaCreacion.year}',
                              style: TextStyle(
                                fontSize: 12,
                                color: theme.textTheme.bodyMedium?.color?.withValues(alpha: 0.7),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: LiturgicalColors.verde.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Text(
                                'Biblia Reina-Valera 1909 (Dominio Público)',
                                style: TextStyle(fontSize: 10, color: LiturgicalColors.verde, fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 20),

            // BOTÓN SIMPLE DE INICIO / CIERRE DE SESIÓN
            _buildSessionButton(context, ref),
            const SizedBox(height: 24),

            // ESTADÍSTICAS EN TIEMPO REAL
            const Text(
              'Estadísticas de Lectura',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            statsAsync.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => const SizedBox.shrink(),
              data: (stats) {
                return Row(
                  children: [
                    _buildStatCard(
                      context: context,
                      icon: Icons.local_fire_department_rounded,
                      color: Colors.deepOrange,
                      value: '${stats["rachaDias"]}',
                      label: 'Días Racha',
                    ),
                    const SizedBox(width: 10),
                    _buildStatCard(
                      context: context,
                      icon: Icons.auto_stories_rounded,
                      color: LiturgicalColors.verde,
                      value: '${stats["capitulosLeidos"]}',
                      label: 'Capítulos',
                    ),
                    const SizedBox(width: 10),
                    _buildStatCard(
                      context: context,
                      icon: Icons.bookmark_added_rounded,
                      color: AppTheme.primaryGold,
                      value: '${stats["pasajesGuardados"]}',
                      label: 'Guardados',
                    ),
                    const SizedBox(width: 10),
                    _buildStatCard(
                      context: context,
                      icon: Icons.edit_note_rounded,
                      color: LiturgicalColors.morado,
                      value: '${stats["anotaciones"]}',
                      label: 'Notas/Subr.',
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 24),

            // ACCESOS RÁPIDOS DEL PERFIL
            const Text(
              'Mi Estudio Personal',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.06),
                ),
              ),
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.bookmark_added_rounded, color: AppTheme.primaryGold),
                    title: const Text('Mis Pasajes Guardados', style: TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(
                      isAuthenticated
                          ? 'Textos favoritos con etiquetas temáticas'
                          : 'Inicia sesión para guardar tus pasajes favoritos',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () {
                      if (!isAuthenticated) {
                        _promptSignInForFeature(
                          context,
                          ref,
                          'Para guardar y consultar tus pasajes favoritos necesitas iniciar sesión.',
                        );
                        return;
                      }
                      ref.read(homeTabIndexProvider.notifier).setTab(3);
                    },
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.sticky_note_2_outlined, color: LiturgicalColors.morado),
                    title: const Text('Mis notas', style: TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(
                      isAuthenticated
                          ? 'Apuntes y reflexiones personales por versículo'
                          : 'Inicia sesión para consultar tus notas personales',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () {
                      if (!isAuthenticated) {
                        _promptSignInForFeature(
                          context,
                          ref,
                          'Para consultar y gestionar tus notas personales necesitas iniciar sesión.',
                        );
                        return;
                      }
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const MyNotesScreen()),
                      );
                    },
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.history_rounded, color: LiturgicalColors.verde),
                    title: const Text('Historial de Lectura', style: TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(
                      isAuthenticated
                          ? 'Registro cronológico de tus lecturas'
                          : 'Inicia sesión para registrar tu historial de lectura',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () {
                      if (!isAuthenticated) {
                        _promptSignInForFeature(
                          context,
                          ref,
                          'Para llevar un historial de lectura y estadísticas necesitas iniciar sesión.',
                        );
                        return;
                      }
                      _showHistoryModal(context, ref);
                    },
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.forum_rounded, color: Color(0xFF2A7B9B)),
                    title: const Text('Foro de la Comunidad', style: TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(
                      isAuthenticated
                          ? 'Peticiones de oración, preguntas y reflexiones'
                          : 'Exclusivo para personas con sesión iniciada',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const ForumScreen()),
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            // COLABORACIÓN COMUNITARIA Y ACERCA DE VERBUM (acceso discreto, no invasivo)
            _buildCollaborationSection(
              context: context,
              isCustodio: isCustodio,
              adminRole: adminRole,
              stats: statsAsync.asData?.value,
            ),
            const SizedBox(height: 24),

            // PREFERENCIAS Y SISTEMA (Solo visible cuando es Custodio de la Palabra)
            if (isCustodio) ...[
              Row(
                children: [
                  const Icon(Icons.auto_awesome_rounded, size: 18, color: AppTheme.primaryGold),
                  const SizedBox(width: 8),
                  const Text(
                    'Ajustes del Scriptorium',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Card(
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(
                    color: AppTheme.primaryGold.withValues(alpha: 0.3),
                  ),
                ),
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.palette_outlined, color: AppTheme.primaryGold),
                      title: const Text('Tema visual'),
                      trailing: DropdownButton<ThemeMode>(
                        value: ref.watch(themeModeStateProvider),
                        underline: const SizedBox(),
                        onChanged: (mode) {
                          if (mode != null) {
                            ref.read(themeModeStateProvider.notifier).setThemeMode(mode);
                          }
                        },
                        items: const [
                          DropdownMenuItem(value: ThemeMode.system, child: Text('Sistema')),
                          DropdownMenuItem(value: ThemeMode.light, child: Text('Claro (Pergamino)')),
                          DropdownMenuItem(value: ThemeMode.dark, child: Text('Oscuro (Carbón)')),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.file_upload_outlined, color: AppTheme.primaryGold),
                      title: const Text('Exportar Relicario (JSON)'),
                      subtitle: const Text('Copia de seguridad local sin servidor'),
                      onTap: () => _exportProfile(context, ref),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.file_download_outlined, color: LiturgicalColors.morado),
                      title: const Text('Importar Relicario (JSON)'),
                      subtitle: const Text('Restaurar datos desde archivo o texto'),
                      onTap: () => _importProfile(context, ref),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
            ],

          ],
        ),
      ),
    );
  }

  Widget _buildSessionButton(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authStateProvider);
    final user = authState.asData?.value;

    if (user != null) {
      return SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.redAccent,
            side: BorderSide(color: Colors.redAccent.withValues(alpha: 0.45)),
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          icon: const Icon(Icons.logout_rounded, size: 18),
          label: const Text(
            'Cerrar Sesión',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
          onPressed: () => _confirmSignOut(context, ref),
        ),
      );
    }

    return SizedBox(
      width: double.infinity,
      child: ElevatedButton.icon(
        style: ElevatedButton.styleFrom(
          backgroundColor: AppTheme.primaryGold,
          foregroundColor: Colors.black,
          elevation: 0,
          padding: const EdgeInsets.symmetric(vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        icon: const Icon(Icons.login_rounded, size: 18),
        label: const Text(
          'Iniciar Sesión',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
        ),
        onPressed: () async {
          final success = await Navigator.push<bool>(
            context,
            MaterialPageRoute(builder: (_) => const AuthScreen()),
          );
          if (success == true && context.mounted) {
            ref.invalidate(userProfileProvider);
            ref.invalidate(bookmarkProvider);
            ref.invalidate(savedPassagesProvider);
            ref.invalidate(readingStatsProvider);
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('¡Sesión iniciada correctamente!')),
            );
          }
        },
      ),
    );
  }

  Widget _buildStatCard({
    required BuildContext context,
    required IconData icon,
    required Color color,
    required String value,
    required String label,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E2024) : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isDark ? Colors.white.withValues(alpha: 0.06) : Colors.black.withValues(alpha: 0.05),
          ),
        ),
        child: Column(
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 6),
            Text(
              value,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: const TextStyle(fontSize: 10, color: Colors.grey),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  void _showAvatarPicker(BuildContext context, WidgetRef ref, UserProfile profile, List<String> avatars) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Elige tu símbolo de devoción', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 16),
              Wrap(
                spacing: 16,
                runSpacing: 16,
                children: avatars.map((a) {
                  return InkWell(
                    onTap: () async {
                      final updated = profile.copyWith(avatar: a);
                      await ref.read(profileRepositoryProvider).updateProfile(updated);
                      ref.invalidate(userProfileProvider);
                      if (!ctx.mounted) return;
                      Navigator.pop(ctx);
                    },
                    borderRadius: BorderRadius.circular(30),
                    child: Container(
                      width: 50,
                      height: 50,
                      decoration: BoxDecoration(
                        color: Colors.grey.withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: Text(a, style: const TextStyle(fontSize: 26)),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        );
      },
    );
  }

  void _showEditNameDialog(BuildContext context, WidgetRef ref, UserProfile profile) {
    final controller = TextEditingController(text: profile.nombre);
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('Editar Nombre'),
          content: TextField(
            controller: controller,
            decoration: const InputDecoration(labelText: 'Tu nombre', border: OutlineInputBorder()),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
            ElevatedButton(
              onPressed: () async {
                if (controller.text.trim().isNotEmpty) {
                  final updated = profile.copyWith(nombre: controller.text.trim());
                  await ref.read(profileRepositoryProvider).updateProfile(updated);
                  ref.invalidate(userProfileProvider);
                }
                if (!ctx.mounted) return;
                Navigator.pop(ctx);
              },
              child: const Text('Guardar'),
            ),
          ],
        );
      },
    );
  }

  void _showHistoryModal(BuildContext context, WidgetRef ref) async {
    final repo = ref.read(profileRepositoryProvider);
    final history = await repo.getReadingHistory();

    if (!context.mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.6,
          maxChildSize: 0.85,
          expand: false,
          builder: (_, controller) {
            return Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Historial de Lectura', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 12),
                  Expanded(
                    child: history.isEmpty
                        ? const Center(child: Text('Sin lecturas registradas aún'))
                        : ListView.builder(
                            controller: controller,
                            itemCount: history.length,
                            itemBuilder: (_, idx) {
                              final h = history[idx];
                              return ListTile(
                                leading: const Icon(Icons.bookmark_border_rounded, color: AppTheme.primaryGold),
                                title: Text('${h.libroNombre ?? "Libro"} ${h.capitulo}'),
                                subtitle: Text(
                                  'Leído el ${h.fecha.day}/${h.fecha.month}/${h.fecha.year} a las ${h.fecha.hour}:${h.fecha.minute.toString().padLeft(2, '0')}',
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _exportProfile(BuildContext context, WidgetRef ref) async {
    final repo = ref.read(profileRepositoryProvider);
    final jsonStr = await repo.exportBackupJson();

    if (!context.mounted) return;
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('Copia de Seguridad JSON'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Tus datos están listos para ser respaldados o migrados sin necesidad de servidor.'),
              const SizedBox(height: 10),
              Container(
                height: 150,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.grey.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SingleChildScrollView(
                  child: Text(jsonStr, style: const TextStyle(fontSize: 10, fontFamily: 'monospace')),
                ),
              ),
            ],
          ),
          actions: [
            ElevatedButton.icon(
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: const Text('Copiar JSON'),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: jsonStr));
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Copia de seguridad JSON copiada al portapapeles')),
                );
              },
            ),
          ],
        );
      },
    );
  }

  Future<void> _importProfile(BuildContext context, WidgetRef ref) async {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('Restaurar Perfil JSON'),
          content: TextField(
            controller: controller,
            maxLines: 6,
            decoration: const InputDecoration(
              hintText: 'Pega aquí el contenido JSON exportado...',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
            ElevatedButton(
              onPressed: () async {
                final repo = ref.read(profileRepositoryProvider);
                final ok = await repo.importBackupJson(controller.text.trim());
                if (context.mounted) {
                  Navigator.pop(ctx);
                  if (ok) {
                    ref.invalidate(userProfileProvider);
                    ref.invalidate(bookmarkProvider);
                    ref.invalidate(savedPassagesProvider);
                    ref.invalidate(readingStatsProvider);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Perfil restaurado exitosamente')),
                    );
                  } else {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Error al procesar el formato JSON')),
                    );
                  }
                }
              },
              child: const Text('Restaurar'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _promptSignInForFeature(
    BuildContext context,
    WidgetRef ref,
    String message,
  ) async {
    final goLogin = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Row(
          children: [
            Icon(Icons.lock_person_rounded, color: AppTheme.primaryGold),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                'Inicia sesión en Verbum',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Text(message, style: const TextStyle(fontSize: 13.5, height: 1.4)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Ahora no'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryGold,
              foregroundColor: Colors.black,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Iniciar Sesión / Crear Cuenta',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );

    if (goLogin == true && context.mounted) {
      final success = await Navigator.push<bool>(
        context,
        MaterialPageRoute(builder: (_) => const AuthScreen()),
      );
      if (success == true && context.mounted) {
        ref.invalidate(userProfileProvider);
        ref.invalidate(bookmarkProvider);
        ref.invalidate(savedPassagesProvider);
        ref.invalidate(readingStatsProvider);
      }
    }
  }

  Future<void> _confirmSignOut(BuildContext context, WidgetRef ref) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cerrar Sesión'),
        content: const Text(
          '¿Deseas cerrar tu sesión? La aplicación volverá a cero en este dispositivo, pero tus datos seguirán resguardados en tu cuenta en la nube.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Cerrar sesión', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirm == true) {
      await ref.read(profileRepositoryProvider).clearLocalUserData();
      await AuthService.instance.signOut();
      ref.invalidate(userProfileProvider);
      ref.invalidate(bookmarkProvider);
      ref.invalidate(savedPassagesProvider);
      ref.invalidate(readingStatsProvider);
      // Regresar automáticamente a Inicio (pestaña 0) al cerrar sesión
      ref.read(homeTabIndexProvider.notifier).setTab(0);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Sesión cerrada. La aplicación ha vuelto a cero.')),
        );
      }
    }
  }

  Widget _buildCollaborationSection({
    required BuildContext context,
    required bool isCustodio,
    required AdminRole adminRole,
    required Map<String, dynamic>? stats,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final gold = isDark ? AppTheme.primaryGold : AppTheme.lightGold;
    final sage = isDark ? AppTheme.sageAccent : AppTheme.lightSage;
    final secondaryText = isDark ? AppTheme.mutedIvory : AppTheme.lightMutedInk;
    final savedCount = (stats?['pasajesGuardados'] as int?) ?? 0;
    final notesCount = (stats?['anotaciones'] as int?) ?? 0;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: gold.withValues(alpha: isDark ? 0.24 : 0.3),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      isCustodio
                          ? CollaborationConfig.custodioLabel
                          : CollaborationConfig.caminoAbiertoLabel,
                      style: AppTheme.uiStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: isDark ? AppTheme.ivoryText : AppTheme.lightInk,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: (isCustodio ? gold : sage).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        isCustodio ? 'ACTIVO' : 'GRATUITO',
                        style: AppTheme.uiStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: isCustodio ? gold : sage,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  isCustodio
                      ? 'Relicario ampliado (Custodio): $savedCount/${VerbumPlanLimits.maxCustodioPassages} pasajes · '
                          '$notesCount/${VerbumPlanLimits.maxCustodioAnnotations} anotaciones.'
                      : 'Relicario en Camino Abierto: $savedCount/${VerbumPlanLimits.maxFreePassages} pasajes · '
                          '$notesCount/${VerbumPlanLimits.maxFreeAnnotations} anotaciones.',
                  style: AppTheme.uiStyle(
                    fontSize: 12.5,
                    height: 1.4,
                    color: secondaryText,
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          ListTile(
            leading: Icon(Icons.inventory_2_outlined, color: sage),
            title: const Text(
              'Organizar mi Relicario',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              'Conservar, archivar o exportar tus pasajes y anotaciones',
              style: AppTheme.uiStyle(fontSize: 12, color: secondaryText),
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const OrganizeRelicarioScreen(),
                ),
              );
            },
          ),
          const Divider(height: 1),
          ListTile(
            leading: Icon(Icons.volunteer_activism_outlined, color: gold),
            title: Text(
              isCustodio
                  ? CollaborationConfig.myCollaborationLabel
                  : CollaborationConfig.collaborateLabel,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              isCustodio
                  ? 'Estado de tu colaboración y condiciones'
                  : 'Información sobria sobre Custodio de la Palabra',
              style: AppTheme.uiStyle(fontSize: 12, color: secondaryText),
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const CollaborationScreen(),
                ),
              );
            },
          ),
          const Divider(height: 1),
          ListTile(
            leading: Icon(Icons.mark_email_read_outlined, color: sage),
            title: const Text(
              'Mis comunicaciones y privacidad',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              'Boletín voluntario, documentos legales, exportación y baja',
              style: AppTheme.uiStyle(fontSize: 12, color: secondaryText),
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const MyCommunicationsScreen(),
                ),
              );
            },
          ),
          const Divider(height: 1),
          ListTile(
            leading: Icon(Icons.info_outline_rounded, color: sage),
            title: const Text(
              'Acerca de Verbum',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              CollaborationConfig.institutionalMotto,
              style: AppTheme.uiStyle(fontSize: 12, color: secondaryText),
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const AboutVerbumScreen(),
                ),
              );
            },
          ),
          if (adminRole.canAccessPanel) ...[
            const Divider(height: 1),
            ListTile(
              leading: Icon(Icons.admin_panel_settings_outlined, color: gold),
              title: const Text(
                'Panel de Administración',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                'Acceso privado (${adminRole.label})',
                style: AppTheme.uiStyle(fontSize: 12, color: secondaryText),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const AdminPanelScreen(),
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}
