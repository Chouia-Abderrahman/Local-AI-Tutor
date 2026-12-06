import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/backup/backup_screen.dart';
import '../features/chat/chat_list_screen.dart';
import '../features/chat/chat_screen.dart';
import '../features/home/home_shell.dart';
import '../features/library/document_screen.dart';
import '../features/library/library_screen.dart';
import '../features/library/section_screen.dart';
import '../features/mastery/mastery_screen.dart';
import '../features/model/model_lab_screen.dart';
import '../features/onboarding/onboarding_controller.dart';
import '../features/onboarding/onboarding_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/study/session_screen.dart';
import '../features/study/study_screen.dart';
import '../features/web/web_settings_screen.dart';

final routerProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    initialLocation: '/study',
    // First open: the setup screens, until finished or skipped.
    redirect: (context, state) async {
      if (state.matchedLocation == '/welcome') return null;
      final done = await ref.read(onboardingProvider.future);
      return done ? null : '/welcome';
    },
    routes: [
      GoRoute(
        path: '/welcome',
        builder: (context, state) => const OnboardingScreen(),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => HomeShell(shell: shell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/study',
                builder: (context, state) => const StudyScreen(),
                routes: [
                  GoRoute(
                    path: 'session',
                    builder: (context, state) {
                      // "doc=3" or "doc=3,5" to mix several documents.
                      final ids = [
                        for (final part
                            in (state.uri.queryParameters['doc'] ?? '').split(
                              ',',
                            ))
                          ?int.tryParse(part),
                      ];
                      return SessionScreen(
                        documentIds: ids.isEmpty ? null : ids,
                        sectionId: int.tryParse(
                          state.uri.queryParameters['section'] ?? '',
                        ),
                      );
                    },
                  ),
                  GoRoute(
                    path: 'mastery/:id',
                    builder: (context, state) => MasteryScreen(
                      documentId: int.parse(state.pathParameters['id']!),
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/library',
                builder: (context, state) => const LibraryScreen(),
                routes: [
                  GoRoute(
                    path: 'doc/:id',
                    builder: (context, state) => DocumentScreen(
                      documentId: int.parse(state.pathParameters['id']!),
                    ),
                    routes: [
                      GoRoute(
                        path: 'section/:sectionId',
                        builder: (context, state) => SectionScreen(
                          sectionId: int.parse(
                            state.pathParameters['sectionId']!,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/chat',
                builder: (context, state) => const ChatListScreen(),
                routes: [
                  GoRoute(
                    path: 'conversation',
                    builder: (context, state) => const ChatScreen(),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (context, state) => const SettingsScreen(),
                routes: [
                  GoRoute(
                    path: 'model',
                    builder: (context, state) => const ModelLabScreen(),
                  ),
                  GoRoute(
                    path: 'backup',
                    builder: (context, state) => const BackupScreen(),
                  ),
                  GoRoute(
                    path: 'web',
                    builder: (context, state) => const WebSettingsScreen(),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
