import 'dart:async';

// ignore_for_file: avoid_classes_with_only_static_members, avoid_futureor_void

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:working_router/src/logging.dart' as working_router_logging;
import 'package:working_router/working_router.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('WorkingRouter transitions', () {
    testWidgets('blocks and allows transitions via TransitionResolver', (
      tester,
    ) async {
      final router = _buildRouter(
        resolveTransition: (_, transition) {
          if (transition.to.uri.path == '/a') {
            return const BlockTransition();
          }
          return const AllowTransition();
        },
      );

      router.routeToStatic(Uri(path: '/a'));
      await tester.pump();
      expect(router.nullableData, isNull);

      router.routeToStatic(Uri(path: '/c'));
      await tester.pump();
      expect(router.nullableData!.uri.path, '/c');
    });

    testWidgets('resolves unmatched targets', (
      tester,
    ) async {
      final calls = <String>[];
      final router = _buildRouter(
        noContentWidget: const Text('no-content'),
        resolveTransition: (_, transition) {
          calls.add(transition.to.uri.path);
          if (transition.to.uri.path == '/does-not-exist') {
            return RedirectTransition.toUri(Uri(path: '/c'));
          }
          return const AllowTransition();
        },
      );

      await _pumpRouterApp(tester, router);
      router.routeToStatic(Uri(path: '/c'));
      await tester.pumpAndSettle();

      router.routeToStatic(Uri(path: '/does-not-exist'));
      await tester.pumpAndSettle();

      expect(calls, contains('/c'));
      expect(calls, contains('/does-not-exist'));
      expect(router.nullableData!.uri.path, '/c');
      expect(router.nullableData!.routeNodes, isNotEmpty);
      expect(find.text('no-content'), findsNothing);
    });

    testWidgets(
      'calls afterLeave after redirects and after data update',
      (tester) async {
        final leave = Completer<bool>();
        final calls = <String>[];
        late final WorkingRouter router;
        router = _buildRouter(
          canLeave: () {
            calls.add('canLeave:${router.nullableData!.uri.path}');
            return leave.future;
          },
          resolveTransition: (_, transition) {
            calls.add(
              'decide:${transition.to.uri.path}:${transition.trigger.name}',
            );
            if (transition.to.uri.path == '/a') {
              return RedirectTransition.toUri(Uri(path: '/c'));
            }
            return const AllowTransition();
          },
          afterLeave: (transition) {
            final currentPath = router.nullableData?.uri.path ?? '<null>';
            calls.add(
              'afterLeave:$currentPath:'
              '${transition.to.uri.path}:${transition.trigger.name}',
            );
          },
        );
        router.addListener(() {
          calls.add('listener:${router.nullableData!.uri.path}');
        });

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();
        calls.clear();

        router.routeToStatic(Uri(path: '/a'));
        await tester.pump();

        expect(calls, [
          'decide:/a:programmatic',
          'decide:/c:redirect',
          'canLeave:/a/b',
        ]);
        expect(router.nullableData!.uri.path, '/a/b');

        leave.complete(true);
        await tester.pumpAndSettle();

        expect(calls, [
          'decide:/a:programmatic',
          'decide:/c:redirect',
          'canLeave:/a/b',
          'listener:/c',
          'afterLeave:/c:/c:programmatic',
        ]);
      },
    );

    testWidgets('does not commit when resolved route data is unchanged', (
      tester,
    ) async {
      final calls = <String>[];
      final router = _buildRouter(
        resolveTransition: (_, transition) {
          calls.add('decide:${transition.to.uri.path}');
          return const AllowTransition();
        },
      );
      router.addListener(() {
        calls.add('listener:${router.nullableData!.uri.path}');
      });

      await _pumpRouterApp(tester, router);
      router.routeToStatic(Uri(path: '/a'));
      await tester.pumpAndSettle();
      calls.clear();

      router.routeToStatic(Uri(path: '/a'));
      await tester.pumpAndSettle();

      expect(calls, ['decide:/a']);
      expect(router.nullableData!.uri.path, '/a');
    });

    testWidgets(
      'revalidates the current route as an unchanged X to X attempt',
      (
        tester,
      ) async {
        final transitions = <TransitionRequest>[];
        var canLeaveCalls = 0;
        var afterLeaveCalls = 0;
        final router = _buildRouter(
          resolveTransition: (_, transition) {
            transitions.add(transition);
            return const AllowTransition();
          },
          canLeave: () async {
            canLeaveCalls += 1;
            return true;
          },
          afterLeave: (_) {
            afterLeaveCalls += 1;
          },
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();
        transitions.clear();

        router.revalidate();
        await tester.pumpAndSettle();

        expect(transitions, hasLength(1));
        expect(transitions.single.from!.uri.path, '/a/b');
        expect(transitions.single.to.uri.path, '/a/b');
        expect(
          transitions.single.trigger,
          RouteTransitionTrigger.revalidation,
        );
        expect(transitions.single.policy, RouteTransitionPolicy.standard);
        expect(canLeaveCalls, 0);
        expect(afterLeaveCalls, 0);
        expect(router.nullableData!.uri.path, '/a/b');
      },
    );

    testWidgets(
      'mandatory revalidation skips canLeave and cleans up after commit',
      (tester) async {
        var routeIsInvalid = false;
        var canLeaveCalls = 0;
        final cleanupTransitions = <RouteTransition>[];
        final router = _buildRouter(
          resolveTransition: (_, transition) {
            if (routeIsInvalid &&
                transition.trigger == RouteTransitionTrigger.revalidation &&
                transition.to.uri.path == '/a/b') {
              return RedirectTransition.toUri(
                Uri(path: '/c'),
                policy: RouteTransitionPolicy.mandatory,
              );
            }
            return const AllowTransition();
          },
          canLeave: () async {
            canLeaveCalls += 1;
            return false;
          },
          afterLeave: cleanupTransitions.add,
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();

        routeIsInvalid = true;
        router.revalidate();
        await tester.pumpAndSettle();

        expect(router.nullableData!.uri.path, '/c');
        expect(canLeaveCalls, 0);
        expect(cleanupTransitions, hasLength(1));
        expect(cleanupTransitions.single.from!.uri.path, '/a/b');
        expect(cleanupTransitions.single.to.uri.path, '/c');
        expect(
          cleanupTransitions.single.policy,
          RouteTransitionPolicy.mandatory,
        );
      },
    );

    testWidgets(
      'standard redirect from invalid destination still honors canLeave',
      (tester) async {
        var canLeaveCalls = 0;
        var afterLeaveCalls = 0;
        final router = _buildRouter(
          resolveTransition: (_, transition) {
            if (transition.to.uri.path == '/a') {
              return RedirectTransition.toUri(Uri(path: '/c'));
            }
            return const AllowTransition();
          },
          canLeave: () async {
            canLeaveCalls += 1;
            return false;
          },
          afterLeave: (_) {
            afterLeaveCalls += 1;
          },
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();

        router.routeToStatic(Uri(path: '/a'));
        await tester.pumpAndSettle();

        expect(router.nullableData!.uri.path, '/a/b');
        expect(canLeaveCalls, 1);
        expect(afterLeaveCalls, 0);
      },
    );

    testWidgets(
      'pops page route below a manually popped dialog when routing away',
      (tester) async {
        final routeEvents = <String>[];
        late BuildContext dialogContext;

        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderLocation(
                    id: _Id.a,
                    build: (builder, location) {
                      builder.pathLiteral('a');
                      builder.content = Content.widget(const Text('a'));
                      builder.page = (key, child) {
                        return _RecordingPage(
                          key: key,
                          label: 'a',
                          events: routeEvents,
                          child: child,
                        );
                      };
                    },
                  ),
                  _BuilderLocation(
                    id: _Id.c,
                    build: (builder, location) {
                      builder.pathLiteral('c');
                      builder.content = Content.widget(const Text('c'));
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a'));
        await tester.pumpAndSettle();

        unawaited(
          showDialog<void>(
            context: tester.element(find.text('a')),
            builder: (context) {
              dialogContext = context;
              return const AlertDialog(content: Text('dialog'));
            },
          ),
        );
        await tester.pumpAndSettle();
        routeEvents.clear();

        Navigator.of(dialogContext).pop();
        router.routeToStatic(Uri(path: '/c'));
        await tester.pumpAndSettle();

        expect(routeEvents, contains('didPop:a'));
        expect(find.text('c'), findsOneWidget);
      },
    );

    testWidgets(
      'keeps default transition decisions without pageless routes',
      (tester) async {
        final routeEvents = <String>[];

        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.content = Content.widget(const Text('root'));
                builder.children = [
                  _BuilderLocation(
                    id: _Id.a,
                    build: (builder, location) {
                      builder.pathLiteral('a');
                      builder.content = Content.widget(const Text('a'));
                      builder.page = (key, child) {
                        return _RecordingPage(
                          key: key,
                          label: 'a',
                          events: routeEvents,
                          child: child,
                        );
                      };
                      builder.children = [
                        _BuilderLocation(
                          id: _Id.b,
                          build: (builder, location) {
                            builder.pathLiteral('b');
                            builder.content = Content.widget(const Text('b'));
                            builder.page = (key, child) {
                              return _RecordingPage(
                                key: key,
                                label: 'b',
                                events: routeEvents,
                                child: child,
                              );
                            };
                          },
                        ),
                      ];
                    },
                  ),
                  _BuilderLocation(
                    id: _Id.c,
                    build: (builder, location) {
                      builder.pathLiteral('c');
                      builder.content = Content.widget(const Text('c'));
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();
        routeEvents.clear();

        router.routeToStatic(Uri(path: '/c'));
        await tester.pumpAndSettle();

        expect(routeEvents, contains('didComplete:b'));
        expect(routeEvents, contains('didComplete:a'));
        expect(routeEvents, isNot(contains('didPop:b')));
        expect(routeEvents, isNot(contains('didPop:a')));
        expect(find.text('c'), findsOneWidget);
      },
    );

    testWidgets(
      'calls TransitionResolver with null from after unmatched target',
      (
        tester,
      ) async {
        final fromValues = <WorkingRouterData?>[];
        final router = _buildRouter(
          noContentWidget: const Text('no-content'),
          resolveTransition: (_, transition) {
            if (transition.to.uri.path == '/c') {
              fromValues.add(transition.from);
            }
            return const AllowTransition();
          },
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/does-not-exist'));
        await tester.pumpAndSettle();

        router.routeToStatic(Uri(path: '/c'));
        await tester.pumpAndSettle();

        expect(fromValues.last, isNull);
        expect(router.nullableData!.uri.path, '/c');
        expect(find.text('c'), findsOneWidget);
      },
    );

    testWidgets('redirects transitions to URI and id targets', (tester) async {
      final uriRouter = _buildRouter(
        resolveTransition: (_, transition) {
          if (transition.to.uri.path == '/a') {
            return RedirectTransition.toUri(Uri(path: '/c'));
          }
          return const AllowTransition();
        },
      );

      uriRouter.routeToStatic(Uri(path: '/a'));
      await tester.pump();
      expect(uriRouter.nullableData!.uri.path, '/c');

      final idRouter = _buildRouter(
        resolveTransition: (_, transition) {
          if (transition.to.uri.path == '/a') {
            return RedirectTransition.toId(_PathId.c);
          }
          return const AllowTransition();
        },
      );

      idRouter.routeToStatic(Uri(path: '/a'));
      await tester.pump();
      expect(idRouter.nullableData!.uri.path, '/c');
    });

    testWidgets('re-evaluates redirected targets for chained redirects', (
      tester,
    ) async {
      final calls = <String>[];
      final router = _buildRouter(
        resolveTransition: (_, transition) {
          calls.add('${transition.trigger}:${transition.to.uri.path}');
          if (transition.to.uri.path == '/a') {
            return RedirectTransition.toUri(Uri(path: '/b'));
          }
          if (transition.to.uri.path == '/b') {
            return RedirectTransition.toUri(Uri(path: '/c'));
          }
          return const AllowTransition();
        },
      );

      router.routeToStatic(Uri(path: '/a'));
      await tester.pump();

      expect(router.nullableData!.uri.path, '/c');
      expect(calls, [
        'RouteTransitionTrigger.programmatic:/a',
        'RouteTransitionTrigger.redirect:/b',
        'RouteTransitionTrigger.redirect:/c',
      ]);
    });

    testWidgets('keeps mandatory policy through chained redirects', (
      tester,
    ) async {
      final policies = <RouteTransitionPolicy>[];
      final router = _buildRouter(
        resolveTransition: (_, transition) {
          policies.add(transition.policy);
          if (transition.to.uri.path == '/a') {
            return RedirectTransition.toUri(
              Uri(path: '/b'),
              policy: RouteTransitionPolicy.mandatory,
            );
          }
          if (transition.to.uri.path == '/b') {
            return RedirectTransition.toUri(Uri(path: '/c'));
          }
          return const AllowTransition();
        },
      );

      router.routeToStatic(Uri(path: '/a'));
      await tester.pump();

      expect(router.nullableData!.uri.path, '/c');
      expect(policies, [
        RouteTransitionPolicy.standard,
        RouteTransitionPolicy.mandatory,
        RouteTransitionPolicy.mandatory,
      ]);
    });

    testWidgets('throws when a mandatory redirect chain is blocked', (
      tester,
    ) async {
      final router = _buildRouter(
        resolveTransition: (_, transition) {
          if (transition.to.uri.path == '/a') {
            return RedirectTransition.toUri(
              Uri(path: '/b'),
              policy: RouteTransitionPolicy.mandatory,
            );
          }
          return const BlockTransition();
        },
      );

      expect(() => router.routeToStatic(Uri(path: '/a')), throwsStateError);
      expect(router.nullableData, isNull);
    });

    testWidgets('allows immediate self redirect as no-op', (tester) async {
      final completed = <RouteTransition>[];
      final router = _buildRouter(
        resolveTransition: (_, transition) {
          if (transition.to.uri.path == '/a') {
            return RedirectTransition.toUri(Uri(path: '/a'), cause: #self);
          }
          return const AllowTransition();
        },
        onTransitionCompleted: (_, transition) => completed.add(transition),
      );

      expect(() => router.routeToStatic(Uri(path: '/a')), returnsNormally);
      await tester.pump();
      expect(router.nullableData!.uri.path, '/a');
      expect(
        completed.single.redirects.map(
          (it) => (it.from.uri.path, it.to.uri.path, it.cause),
        ),
        [('/a', '/a', #self)],
      );
    });

    testWidgets('throws on multi-step redirect loop', (tester) async {
      final router = _buildRouter(
        resolveTransition: (_, transition) {
          if (transition.to.uri.path == '/a') {
            return RedirectTransition.toUri(Uri(path: '/b'));
          }
          if (transition.to.uri.path == '/b') {
            return RedirectTransition.toUri(Uri(path: '/a'));
          }
          return const AllowTransition();
        },
      );

      expect(() => router.routeToStatic(Uri(path: '/a')), throwsStateError);
    });

    testWidgets('throws when redirect limit is exceeded', (tester) async {
      var redirectCount = 0;
      final router = _buildRouter(
        redirectLimit: 2,
        resolveTransition: (_, transition) {
          redirectCount += 1;
          return RedirectTransition.toUri(Uri(path: '/r$redirectCount'));
        },
      );

      expect(() => router.routeToStatic(Uri(path: '/a')), throwsStateError);
    });

    testWidgets('replace browser history routes report as neglect', (
      tester,
    ) async {
      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _BuilderLocation(
            id: _Id.root,
            build: (builder, location) {
              builder.children = [
                _BuilderLocation(
                  id: _Id.a,
                  build: (builder, location) {
                    builder.pathLiteral('remembered');
                    builder.content = Content.widget(
                      const Text('remembered'),
                    );
                  },
                ),
                _BuilderLocation(
                  id: _Id.b,
                  build: (builder, location) {
                    builder.browserHistory = RouteBrowserHistory.replace;
                    builder.pathLiteral('replaced');
                    builder.content = Content.widget(
                      const Text('replaced'),
                    );
                  },
                ),
              ];
            },
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
      );
      final informationProvider =
          router.routeInformationProvider! as WorkingRouteInformationProvider;

      await _pumpRouterApp(tester, router);
      informationProvider.debugReportedTypes.clear();

      router.routeToStatic(Uri(path: '/remembered'));
      await tester.pumpAndSettle();
      expect(
        informationProvider.debugReportedTypes.last,
        isNot(
          RouteInformationReportingType.neglect,
        ),
      );

      informationProvider.debugReportedTypes.clear();
      router.routeToStatic(Uri(path: '/replaced'));
      await tester.pumpAndSettle();
      expect(
        informationProvider.debugReportedTypes.last,
        RouteInformationReportingType.neglect,
      );

      informationProvider.debugReportedTypes.clear();
      router.routeToStatic(Uri(path: '/remembered'));
      await tester.pumpAndSettle();
      expect(
        informationProvider.debugReportedTypes.last,
        RouteInformationReportingType.neglect,
      );
    });

    testWidgets('logs committed transitions', (tester) async {
      final logs = <LogRecord>[];
      final previousHierarchicalLoggingEnabled = hierarchicalLoggingEnabled;
      hierarchicalLoggingEnabled = true;
      final subscription = working_router_logging.logger.onRecord.listen(
        logs.add,
      );
      addTearDown(() async {
        await subscription.cancel();
        hierarchicalLoggingEnabled = previousHierarchicalLoggingEnabled;
      });

      final router = _buildRouter();

      router.routeToStatic(Uri(path: '/a/b', queryParameters: {'q': '1'}));
      await tester.pump();

      expect(logs, hasLength(1));
      expect(logs.single.level, Level.INFO);
      expect(
        logs.single.message,
        contains('transition programmatic: <none> -> /a/b?q=1'),
      );
      expect(logs.single.message, contains('leaf: _PathLocation'));
      expect(logs.single.message, contains('path template: /a/b'));
      expect(
        logs.single.message,
        contains('route chain: _PathLocation > _PathLocation > _PathLocation'),
      );
      expect(logs.single.message, contains('query parameters: {q: 1}'));
    });

    testWidgets('logs the redirect chain of a committed transition', (
      tester,
    ) async {
      final logs = <LogRecord>[];
      final previousHierarchicalLoggingEnabled = hierarchicalLoggingEnabled;
      hierarchicalLoggingEnabled = true;
      final subscription = working_router_logging.logger.onRecord.listen(
        logs.add,
      );
      addTearDown(() async {
        await subscription.cancel();
        hierarchicalLoggingEnabled = previousHierarchicalLoggingEnabled;
      });

      final router = _buildRouter(
        resolveTransition: (_, request) {
          return switch (request.to.uri.path) {
            '/a' => RedirectTransition.toUri(Uri(path: '/a/b')),
            '/a/b' => RedirectTransition.toUri(Uri(path: '/c')),
            _ => const AllowTransition(),
          };
        },
      );

      router.routeToStatic(Uri(path: '/does-not-exist'));
      await tester.pump();
      logs.clear();

      router.routeToStatic(Uri(path: '/a'));
      await tester.pump();

      expect(
        logs.single.message,
        contains('transition programmatic: /does-not-exist -> /c'),
      );
      expect(
        logs.single.message,
        contains('redirects: /a -> /a/b, /a/b -> /c'),
      );
    });
  });

  group('WorkingRouter onTransitionCompleted', () {
    testWidgets(
      'reports every redirect of a chain in order with its cause',
      (tester) async {
        final completed = <RouteTransition>[];
        final router = _buildRouter(
          resolveTransition: (_, request) {
            return switch (request.to.uri.path) {
              '/a' => RedirectTransition.toUriString('/a/b', cause: #first),
              '/a/b' => RedirectTransition.toUri(Uri(path: '/')),
              '/' => RedirectTransition.toId(_PathId.c, cause: #third),
              _ => const AllowTransition(),
            };
          },
          onTransitionCompleted: (_, transition) => completed.add(transition),
        );

        router.routeToStatic(Uri(path: '/a'));
        await tester.pump();

        expect(router.nullableData?.uri.path, '/c');
        final transition = completed.single;
        expect(transition.trigger, RouteTransitionTrigger.programmatic);
        expect(transition.to.uri.path, '/c');
        expect(transition.changed, isTrue);
        expect(
          transition.redirects.map(
            (it) => (it.from.uri.path, it.to.uri.path, it.cause),
          ),
          [
            ('/a', '/a/b', #first),
            ('/a/b', '/', null),
            ('/', '/c', #third),
          ],
        );
      },
    );

    testWidgets(
      'reports a committed attempt once, after listeners and afterLeave',
      (tester) async {
        final calls = <String>[];
        final afterLeaveTransitions = <RouteTransition>[];
        final completed = <RouteTransition>[];
        late final WorkingRouter router;
        router = _buildRouter(
          resolveTransition: (_, request) {
            if (request.to.uri.path == '/a') {
              return RedirectTransition.toUri(
                Uri(path: '/c'),
                cause: 'forbidden',
              );
            }
            return const AllowTransition();
          },
          afterLeave: (transition) {
            calls.add('afterLeave');
            afterLeaveTransitions.add(transition);
          },
          onTransitionCompleted: (completedRouter, transition) {
            expect(completedRouter, same(router));
            calls.add('completed:${router.nullableData?.uri.path}');
            completed.add(transition);
          },
        );
        router.addListener(() => calls.add('listener'));

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();
        calls.clear();
        completed.clear();

        router.routeToStatic(Uri(path: '/a'));
        await tester.pumpAndSettle();

        expect(calls, ['listener', 'afterLeave', 'completed:/c']);
        expect(completed, hasLength(1));
        expect(afterLeaveTransitions.single, same(completed.single));
        final transition = completed.single;
        expect(transition.from?.uri.path, '/a/b');
        expect(transition.to.uri.path, '/c');
        expect(transition.redirects.single.cause, 'forbidden');
      },
    );

    testWidgets(
      'reports a redirect back to the current route as unchanged',
      (tester) async {
        var listenerCalls = 0;
        final completed = <RouteTransition>[];
        final router = _buildRouter(
          resolveTransition: (_, request) {
            if (request.to.uri.path == '/a') {
              return RedirectTransition.toUri(
                Uri(path: '/c'),
                cause: 'forbidden',
              );
            }
            return const AllowTransition();
          },
          onTransitionCompleted: (_, transition) => completed.add(transition),
        );
        router.addListener(() => listenerCalls += 1);

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/c'));
        await tester.pumpAndSettle();
        listenerCalls = 0;
        completed.clear();

        router.routeToStatic(Uri(path: '/a'));
        await tester.pumpAndSettle();

        expect(listenerCalls, 0);
        expect(router.nullableData?.uri.path, '/c');
        final transition = completed.single;
        expect(transition.changed, isFalse);
        expect(transition.from?.uri.path, '/c');
        expect(transition.to.uri.path, '/c');
        expect(transition.redirects.single.cause, 'forbidden');
      },
    );

    testWidgets('does not report an attempt that the resolver blocks', (
      tester,
    ) async {
      final completed = <RouteTransition>[];
      final router = _buildRouter(
        resolveTransition: (_, request) {
          if (request.to.uri.path == '/a') {
            return const BlockTransition();
          }
          return const AllowTransition();
        },
        onTransitionCompleted: (_, transition) => completed.add(transition),
      );

      router.routeToStatic(Uri(path: '/c'));
      await tester.pump();
      completed.clear();

      router.routeToStatic(Uri(path: '/a'));
      await tester.pump();

      expect(router.nullableData?.uri.path, '/c');
      expect(completed, isEmpty);
    });

    testWidgets('does not report an attempt that canLeave declines', (
      tester,
    ) async {
      final completed = <RouteTransition>[];
      final router = _buildRouter(
        resolveTransition: (_, request) {
          if (request.to.uri.path == '/a') {
            return RedirectTransition.toUri(Uri(path: '/c'), cause: 'cause');
          }
          return const AllowTransition();
        },
        canLeave: () async => false,
        onTransitionCompleted: (_, transition) => completed.add(transition),
      );

      await _pumpRouterApp(tester, router);
      router.routeToStatic(Uri(path: '/a/b'));
      await tester.pumpAndSettle();
      completed.clear();

      router.routeToStatic(Uri(path: '/a'));
      await tester.pumpAndSettle();

      expect(router.nullableData?.uri.path, '/a/b');
      expect(completed, isEmpty);
    });

    testWidgets('does not report a superseded attempt', (tester) async {
      final firstLeave = Completer<bool>();
      var canLeaveCalls = 0;
      final completed = <RouteTransition>[];
      final router = _buildRouter(
        canLeave: () {
          canLeaveCalls += 1;
          if (canLeaveCalls == 1) {
            return firstLeave.future;
          }
          return Future.value(true);
        },
        onTransitionCompleted: (_, transition) => completed.add(transition),
      );

      await _pumpRouterApp(tester, router);
      router.routeToStatic(Uri(path: '/a/b'));
      await tester.pumpAndSettle();
      completed.clear();

      router.routeToStatic(Uri(path: '/a'));
      router.routeToStatic(Uri(path: '/c'));
      await tester.pumpAndSettle();
      firstLeave.complete(true);
      await tester.pumpAndSettle();

      expect(router.nullableData?.uri.path, '/c');
      expect(completed.map((it) => it.to.uri.path), ['/c']);
    });

    testWidgets(
      'reports a mandatory revalidation redirect with its cause',
      (tester) async {
        var routeIsInvalid = false;
        final completed = <RouteTransition>[];
        final router = _buildRouter(
          resolveTransition: (_, request) {
            if (routeIsInvalid &&
                request.trigger == RouteTransitionTrigger.revalidation) {
              return RedirectTransition.toUri(
                Uri(path: '/c'),
                policy: .mandatory,
                cause: 'revoked',
              );
            }
            return const AllowTransition();
          },
          canLeave: () async => false,
          onTransitionCompleted: (_, transition) => completed.add(transition),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();
        completed.clear();

        routeIsInvalid = true;
        router.revalidate();
        await tester.pumpAndSettle();

        expect(router.nullableData?.uri.path, '/c');
        final transition = completed.single;
        expect(transition.trigger, RouteTransitionTrigger.revalidation);
        expect(transition.policy, RouteTransitionPolicy.mandatory);
        expect(transition.redirects.single.cause, 'revoked');
      },
    );

    testWidgets(
      'reports an unchanged attempt without redirects as unchanged',
      (tester) async {
        final completed = <RouteTransition>[];
        final router = _buildRouter(
          onTransitionCompleted: (_, transition) => completed.add(transition),
        );

        router.routeToStatic(Uri(path: '/c'));
        await tester.pump();
        completed.clear();

        router.routeToStatic(Uri(path: '/c'));
        await tester.pump();

        final transition = completed.single;
        expect(transition.changed, isFalse);
        expect(transition.redirects, isEmpty);
        expect(transition.to.uri.path, '/c');
      },
    );

    testWidgets(
      'reports a failing callback without affecting the attempt',
      (tester) async {
        final reportedContexts = <String>[];
        final router = _buildRouter(
          onTransitionCompleted: (_, _) => throw Exception('callback failed'),
        );
        final previousOnError = FlutterError.onError;
        FlutterError.onError = (details) {
          reportedContexts.add(details.context.toString());
        };

        router.routeToStatic(Uri(path: '/c'));
        await tester.pump();
        // An unchanged attempt completes synchronously inside the routing
        // call, which must not rethrow the callback's error.
        router.routeToStatic(Uri(path: '/c'));
        await tester.pump();

        // flutter_test requires the original handler before any expect.
        FlutterError.onError = previousOnError;
        expect(router.nullableData?.uri.path, '/c');
        expect(reportedContexts, [
          contains('WorkingRouter.onTransitionCompleted'),
          contains('WorkingRouter.onTransitionCompleted'),
        ]);
      },
    );
  });

  group('routeToConfigurationFromRouteInformation', () {
    testWidgets('replaces the history entry of a redirected typed URL', (
      tester,
    ) async {
      tester.platformDispatcher.defaultRouteNameTestValue = '/a';
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      final router = _buildRouter(resolveTransition: _redirectAToC);

      await _pumpRouterApp(tester, router);
      await tester.pumpAndSettle();

      expect(router.nullableData?.uri.path, '/c');
      expect(
        _informationProviderOf(router).debugReportedTypes.last,
        RouteInformationReportingType.neglect,
      );
    });

    testWidgets('replaces the history entry of redirected route information', (
      tester,
    ) async {
      final router = _buildRouter(resolveTransition: _redirectAToC);
      final informationProvider = _informationProviderOf(router);

      await _pumpRouterApp(tester, router);
      router.routeToStatic(Uri(path: '/a/b'));
      await tester.pumpAndSettle();
      informationProvider.debugReportedTypes.clear();

      await informationProvider.didPushRouteInformation(
        RouteInformation(uri: Uri(path: '/a')),
      );
      await tester.pumpAndSettle();

      expect(router.nullableData?.uri.path, '/c');
      expect(
        informationProvider.debugReportedTypes.last,
        RouteInformationReportingType.neglect,
      );
    });

    testWidgets(
      'replaces the history entry of redirected route information while a '
      'leave guard is pending',
      (tester) async {
        final leave = Completer<bool>();
        final router = _buildRouter(
          resolveTransition: _redirectAToC,
          canLeave: () => leave.future,
        );
        final informationProvider = _informationProviderOf(router);

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();
        informationProvider.debugReportedTypes.clear();

        await informationProvider.didPushRouteInformation(
          RouteInformation(uri: Uri(path: '/a')),
        );
        await tester.pump();
        await tester.pump();

        // Flutter's Router reports the still committed route while the guard
        // is pending. That report must replace the entry of the redirected
        // URI instead of pushing a new one above it.
        expect(router.nullableData?.uri.path, '/a/b');
        expect(informationProvider.debugReportedTypes, isNotEmpty);

        leave.complete(true);
        await tester.pumpAndSettle();

        expect(router.nullableData?.uri.path, '/c');
        expect(
          informationProvider.debugReportedTypes,
          everyElement(RouteInformationReportingType.neglect),
        );
      },
    );

    testWidgets(
      'replaces the history entry of route information redirected back to the '
      'current route',
      (tester) async {
        final completed = <RouteTransition>[];
        final router = _buildRouter(
          resolveTransition: _redirectAToC,
          onTransitionCompleted: (_, transition) => completed.add(transition),
        );
        final informationProvider = _informationProviderOf(router);

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/c'));
        await tester.pumpAndSettle();
        informationProvider.debugReportedTypes.clear();
        completed.clear();

        await informationProvider.didPushRouteInformation(
          RouteInformation(uri: Uri(path: '/a')),
        );
        await tester.pumpAndSettle();

        expect(completed.single.changed, isFalse);
        expect(router.nullableData?.uri.path, '/c');
        expect(
          informationProvider.debugReportedTypes.last,
          RouteInformationReportingType.neglect,
        );
      },
    );

    testWidgets(
      'keeps the report type of route information without a redirect',
      (
        tester,
      ) async {
        final router = _buildRouter(resolveTransition: _redirectAToC);
        final informationProvider = _informationProviderOf(router);

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/c'));
        await tester.pumpAndSettle();
        informationProvider.debugReportedTypes.clear();

        await informationProvider.didPushRouteInformation(
          RouteInformation(uri: Uri(path: '/a/b')),
        );
        await tester.pumpAndSettle();

        expect(router.nullableData?.uri.path, '/a/b');
        expect(
          informationProvider.debugReportedTypes,
          everyElement(isNot(RouteInformationReportingType.neglect)),
        );
      },
    );

    testWidgets(
      'replaces the history entry of redirected route information when a '
      'navigation follows in the same frame',
      (tester) async {
        final router = _buildRouter(
          resolveTransition: _redirectAToC,
          onTransitionCompleted: (router, transition) {
            if (transition.redirects.isNotEmpty) {
              router.routeToStatic(Uri(path: '/a/b'));
            }
          },
        );
        final informationProvider = _informationProviderOf(router);

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/'));
        await tester.pumpAndSettle();
        informationProvider.debugReportedTypes.clear();

        await informationProvider.didPushRouteInformation(
          RouteInformation(uri: Uri(path: '/a')),
        );
        await tester.pumpAndSettle();

        expect(router.nullableData?.uri.path, '/a/b');
        expect(
          informationProvider.debugReportedTypes,
          everyElement(RouteInformationReportingType.neglect),
        );
      },
    );
  });

  group('routeTo', () {
    testWidgets(
      'throws AssertionError when called while the resolver runs',
      (tester) => _expectNavigationFromResolverFails(
        tester,
        from: Uri(path: '/a/b'),
        navigate: (router) => router.routeTo(
          StaticRouteTarget(Uri(path: '/a')),
        ),
      ),
    );

    testWidgets(
      'supersedes the navigation being resolved when called while the '
      'resolver runs without assertions',
      (tester) async {
        var navigateFromResolver = false;
        late final WorkingRouter router;
        router = _buildRouter(
          resolveTransition: (_, request) {
            if (navigateFromResolver && request.to.uri.path == '/c') {
              navigateFromResolver = false;
              router.routeTo(StaticRouteTarget(Uri(path: '/a')));
            }
            return const AllowTransition();
          },
        )..debugAssertNoNavigationWhileResolving = false;

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();

        navigateFromResolver = true;
        router.routeToStatic(Uri(path: '/c'));
        await tester.pumpAndSettle();

        expect(router.nullableData?.uri.path, '/a');
      },
    );
  });

  group('routeToStatic', () {
    testWidgets(
      'throws AssertionError when called while the resolver runs',
      (tester) => _expectNavigationFromResolverFails(
        tester,
        from: Uri(path: '/a/b'),
        navigate: (router) => router.routeToStatic(Uri(path: '/a')),
      ),
    );

    testWidgets('adds a history entry for a programmatic redirect', (
      tester,
    ) async {
      final router = _buildRouter(resolveTransition: _redirectAToC);
      final informationProvider = _informationProviderOf(router);

      await _pumpRouterApp(tester, router);
      router.routeToStatic(Uri(path: '/a/b'));
      await tester.pumpAndSettle();
      informationProvider.debugReportedTypes.clear();

      router.routeToStatic(Uri(path: '/a'));
      await tester.pumpAndSettle();

      expect(router.nullableData?.uri.path, '/c');
      expect(
        informationProvider.debugReportedTypes.last,
        isNot(RouteInformationReportingType.neglect),
      );
    });

    testWidgets(
      'replaces the history entry for a programmatic redirect to a replacing '
      'route',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderLocation(
                    id: _Id.a,
                    build: (builder, location) {
                      builder.pathLiteral('remembered');
                      builder.content = Content.widget(
                        const Text('remembered'),
                      );
                    },
                  ),
                  _BuilderLocation(
                    id: _Id.b,
                    build: (builder, location) {
                      builder.browserHistory = .replace;
                      builder.pathLiteral('replaced');
                      builder.content = Content.widget(const Text('replaced'));
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
          resolveTransition: (_, request) {
            if (request.to.uri.path == '/redirected') {
              return RedirectTransition.toUri(Uri(path: '/replaced'));
            }
            return const AllowTransition();
          },
        );
        final informationProvider = _informationProviderOf(router);

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/remembered'));
        await tester.pumpAndSettle();
        informationProvider.debugReportedTypes.clear();

        router.routeToStatic(Uri(path: '/redirected'));
        await tester.pumpAndSettle();

        expect(router.nullableData?.uri.path, '/replaced');
        expect(
          informationProvider.debugReportedTypes.last,
          RouteInformationReportingType.neglect,
        );
      },
    );
  });

  group('WorkingRouter canLeave', () {
    testWidgets('blocks route change when canLeave resolves false', (
      tester,
    ) async {
      final leave = Completer<bool>();
      var callCount = 0;
      final router = _buildRouter(
        canLeave: () {
          callCount += 1;
          return leave.future;
        },
      );

      await _pumpApp(tester, router);
      router.routeToStatic(Uri(path: '/a/b'));
      await tester.pumpAndSettle();
      expect(router.nullableData!.uri.path, '/a/b');

      router.routeToStatic(Uri(path: '/a'));
      await tester.pump();
      expect(router.nullableData!.uri.path, '/a/b');
      expect(callCount, 1);

      leave.complete(false);
      await tester.pumpAndSettle();
      expect(router.nullableData!.uri.path, '/a/b');
    });

    testWidgets('reports a failing canLeave and keeps the current route', (
      tester,
    ) async {
      final leave = Completer<bool>();
      final reportedContexts = <String>[];
      final router = _buildRouter(canLeave: () => leave.future);

      await _pumpApp(tester, router);
      router.routeToStatic(Uri(path: '/a/b'));
      await tester.pumpAndSettle();

      final previousOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        reportedContexts.add(details.context.toString());
      };
      router.routeToStatic(Uri(path: '/c'));
      await tester.pump();
      leave.completeError(Exception('canLeave failed'));
      await tester.pumpAndSettle();

      // flutter_test requires the original handler before any expect.
      FlutterError.onError = previousOnError;
      expect(reportedContexts, [contains('LocationObserver.canLeave')]);
      expect(router.nullableData?.uri.path, '/a/b');
    });

    testWidgets('discards stale async canLeave request', (tester) async {
      final firstLeave = Completer<bool>();
      var callCount = 0;
      final router = _buildRouter(
        canLeave: () {
          callCount += 1;
          if (callCount == 1) {
            return firstLeave.future;
          }
          return Future.value(true);
        },
      );

      await _pumpApp(tester, router);
      router.routeToStatic(Uri(path: '/a/b'));
      await tester.pumpAndSettle();
      expect(router.nullableData!.uri.path, '/a/b');

      router.routeToStatic(Uri(path: '/a'));
      router.routeToStatic(Uri(path: '/c'));
      await tester.pumpAndSettle();
      expect(router.nullableData!.uri.path, '/c');
      expect(callCount, 2);

      firstLeave.complete(true);
      await tester.pumpAndSettle();
      expect(router.nullableData!.uri.path, '/c');
    });

    testWidgets('allows route change when canLeave resolves true', (
      tester,
    ) async {
      final leave = Completer<bool>();
      final router = _buildRouter(canLeave: () => leave.future);

      await _pumpApp(tester, router);
      router.routeToStatic(Uri(path: '/a/b'));
      await tester.pumpAndSettle();
      expect(router.nullableData!.uri.path, '/a/b');

      router.routeToStatic(Uri(path: '/a'));
      await tester.pump();
      expect(router.nullableData!.uri.path, '/a/b');

      leave.complete(true);
      await tester.pumpAndSettle();
      expect(router.nullableData!.uri.path, '/a');
    });

    testWidgets(
      'mandatory revalidation supersedes a pending standard guard',
      (tester) async {
        final pendingLeave = Completer<bool>();
        var routeIsInvalid = false;
        var afterLeaveCalls = 0;
        final router = _buildRouter(
          resolveTransition: (_, transition) {
            if (routeIsInvalid &&
                transition.trigger == RouteTransitionTrigger.revalidation) {
              return RedirectTransition.toUri(
                Uri(path: '/c'),
                policy: RouteTransitionPolicy.mandatory,
              );
            }
            return const AllowTransition();
          },
          canLeave: () => pendingLeave.future,
          afterLeave: (_) {
            afterLeaveCalls += 1;
          },
        );

        await _pumpApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();

        router.routeToStatic(Uri(path: '/a'));
        await tester.pump();
        expect(router.nullableData!.uri.path, '/a/b');

        routeIsInvalid = true;
        router.revalidate();
        await tester.pumpAndSettle();

        expect(router.nullableData!.uri.path, '/c');
        expect(afterLeaveCalls, 1);

        pendingLeave.complete(true);
        await tester.pumpAndSettle();

        expect(router.nullableData!.uri.path, '/c');
        expect(afterLeaveCalls, 1);
      },
    );
  });

  group('WorkingRouter multi-observer canLeave', () {
    testWidgets('runs all leaving canLeave callbacks when all allow', (
      tester,
    ) async {
      final calls = <String>[];
      final router = _buildOrderRouter(
        canLeaveA: () async {
          calls.add('a');
          return true;
        },
        canLeaveB: () async {
          calls.add('b');
          return true;
        },
      );

      await _pumpApp(tester, router);
      router.routeToStatic(Uri(path: '/a/b'));
      await tester.pumpAndSettle();
      router.routeToStatic(Uri(path: '/c'));
      await tester.pumpAndSettle();

      expect(calls, unorderedEquals(['a', 'b']));
      expect(router.nullableData!.uri.path, '/c');
    });

    testWidgets(
      'blocks transition when one leaving canLeave returns false',
      (
        tester,
      ) async {
        final calls = <String>[];
        final router = _buildOrderRouter(
          canLeaveA: () async {
            calls.add('a');
            return true;
          },
          canLeaveB: () async {
            calls.add('b');
            return false;
          },
        );

        await _pumpApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();
        router.routeToStatic(Uri(path: '/c'));
        await tester.pumpAndSettle();

        expect(calls, isNotEmpty);
        expect(calls, contains('b'));
        expect(router.nullableData!.uri.path, '/a/b');
      },
    );

    testWidgets(
      'runs all afterLeave callbacks innermost first and isolates failures',
      (tester) async {
        final calls = <String>[];
        final errors = <FlutterErrorDetails>[];
        final previousOnError = FlutterError.onError;
        FlutterError.onError = errors.add;

        final pendingCleanup = Completer<void>();
        final router = _buildOrderRouter(
          afterLeaveA: (_) {
            calls.add('a');
            throw StateError('a cleanup failed');
          },
          afterLeaveB: (_) {
            calls.add('b');
            return pendingCleanup.future;
          },
        );

        late String pathAfterCleanupStarted;
        late String pathWhileCleanupPending;
        try {
          await _pumpApp(tester, router);
          router.routeToStatic(Uri(path: '/a/b'));
          await tester.pumpAndSettle();

          router.routeToStatic(Uri(path: '/c'));
          await tester.pump();
          pathAfterCleanupStarted = router.nullableData!.uri.path;

          router.routeToStatic(Uri(path: '/a'));
          await tester.pumpAndSettle();
          pathWhileCleanupPending = router.nullableData!.uri.path;

          pendingCleanup.completeError(StateError('b cleanup failed'));
          await tester.pumpAndSettle();
        } finally {
          FlutterError.onError = previousOnError;
        }

        expect(pathAfterCleanupStarted, '/c');
        expect(pathWhileCleanupPending, '/a');
        expect(calls, ['b', 'a']);
        expect(errors, hasLength(2));
        expect(
          errors.map((error) => error.exception),
          everyElement(isA<StateError>()),
        );
      },
    );
  });

  group('WorkingRouter navigation behavior', () {
    testWidgets('routeBack keeps selected query and path parameters', (
      tester,
    ) async {
      final router = _buildParamRouter();

      router.routeToStatic(Uri.parse('/item/42/details?keep=1&drop=2'));
      await tester.pump();
      final itemLocation = router.nullableData!.routeNodes
          .whereType<_ItemLocation>()
          .last;
      expect(router.nullableData!.uri.path, '/item/42/details');
      expect(router.nullableData!.paramOrNull(itemLocation.idParameter), '42');

      router.routeBack();
      await tester.pump();
      expect(router.nullableData!.uri.path, '/item/42');
      expect(router.nullableData!.paramOrNull(itemLocation.idParameter), '42');
      expect(router.nullableData!.queryParameters.unlock, {'keep': '1'});

      router.routeBack();
      await tester.pump();
      expect(router.nullableData!.uri.path, '/');
      expect(
        router.nullableData!.paramOrNull(itemLocation.idParameter),
        isNull,
      );
      expect(router.nullableData!.queryParameters.isEmpty, true);
    });

    testWidgets('routeBackFrom ignores deeper active descendants', (
      tester,
    ) async {
      final router = _buildRouter();

      router.routeToStatic(Uri.parse('/a/b'));
      await tester.pump();

      final ancestorLocation = router.nullableData!.routeNodes
          .whereType<_PathLocation>()
          .singleWhere((location) => location.id == _PathId.a);

      router.routeBackFrom(ancestorLocation);
      await tester.pump();

      expect(router.nullableData!.uri.path, '/');
      expect(
        router.nullableData!.routeNodes
            .whereType<AnyLocation>()
            .map((location) => location.id)
            .toList(),
        [_PathId.root],
      );
    });

    testWidgets(
      'non-rendering location leaves its parent page visible while staying active',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.content = Content.widget(const Text('root'));
                builder.children = [
                  _BuilderLocation(
                    id: _Id.a,
                    build: (builder, location) {
                      builder.pathLiteral('settings');
                      builder.content = Content.widget(const Text('settings'));
                      builder.children = [
                        _BuilderLocation(
                          id: _Id.b,
                          build: (builder, location) {
                            builder.pathLiteral('edit');
                            builder.content = const Content.none();
                          },
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/settings/edit'));
        await tester.pumpAndSettle();

        expect(find.text('settings'), findsOneWidget);
        expect(find.text('root'), findsNothing);
        expect(router.nullableData!.uri.path, '/settings/edit');
        expect(router.nullableData!.leaf?.id, _Id.b);
      },
    );

    testWidgets(
      'routeToId keeps query parameters shared by current and target chains',
      (tester) async {
        final router = _buildParamRouter();

        router.routeToStatic(
          Uri.parse('/item/42/details?keep=1&detail=2&drop=3'),
        );
        await tester.pump();

        router.routeToId(
          _ParamId.item,
          writePathParameters: (nodes, path) {
            for (final node in nodes) {
              if (node is _ItemLocation) {
                path(node, node.boundIdParameter, '42');
              }
            }
          },
        );
        await tester.pump();

        expect(router.nullableData!.uri.path, '/item/42');
        expect(router.nullableData!.queryParameters.unlock, {'keep': '1'});
      },
    );

    testWidgets(
      'route target parameter writes are reusable across routeTo calls',
      (tester) async {
        final router = _buildParamRouter();
        final target = IdRouteTarget(
          _ParamId.item,
          writePathParameters: (nodes, path) {
            var itemMatchIndex = 0;
            for (final node in nodes) {
              if (node is _ItemLocation) {
                switch (itemMatchIndex++) {
                  case 0:
                    path(node, node.boundIdParameter, '42');
                }
              }
            }
          },
          writeQueryParameters: (nodes, query) {
            var itemMatchIndex = 0;
            for (final node in nodes) {
              if (node is _ItemLocation) {
                switch (itemMatchIndex++) {
                  case 0:
                    query(node, node.boundKeep, 'yes');
                }
              }
            }
          },
        );

        await _pumpRouterApp(tester, router);
        router.routeTo(target);
        await tester.pumpAndSettle();

        expect(router.nullableData!.uri, Uri.parse('/item/42?keep=yes'));

        router.routeToStatic(Uri.parse('/item/99/details?keep=no&detail=open'));
        await tester.pumpAndSettle();
        router.routeTo(target);
        await tester.pumpAndSettle();

        expect(router.nullableData!.uri, Uri.parse('/item/42?keep=yes'));
      },
    );

    testWidgets('routeToId throws for structural route node ids', (
      tester,
    ) async {
      final shellId = RouteNodeId<Shell>();
      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _BuilderLocation(
            id: _Id.root,
            build: (builder, location) {
              builder.content = Content.widget(const Text('root'));
              builder.children = [
                Shell(
                  id: shellId,
                  build: (builder, shell, routerKey) {
                    builder.pathLiteral('shell');
                    builder.children = [
                      _BuilderLocation(
                        id: _Id.b,
                        build: (builder, location) {
                          builder.pathLiteral('detail');
                          builder.content = Content.widget(
                            const Text('detail'),
                          );
                        },
                      ),
                    ];
                  },
                ),
              ];
            },
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
      );

      await _pumpRouterApp(tester, router);

      expect(
        () => router.routeToId(shellId),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('only supports ids declared on locations'),
          ),
        ),
      );
    });

    testWidgets(
      'keeps unmatched uri and empty matched state for unknown path',
      (
        tester,
      ) async {
        final router = _buildRouter();

        router.routeToStatic(
          Uri(path: '/does-not-exist', queryParameters: {'q': '1'}),
        );
        await tester.pump();

        final data = router.nullableData!;
        expect(data.routeNodes, isEmpty);
        expect(data.leaf, isNull);
        expect(data.uri.path, '/does-not-exist');
        expect(data.uri.queryParameters['q'], '1');
        expect(data.queryParameters, isEmpty);
      },
    );

    testWidgets('routeToChildWhere is a no-op for unknown path', (
      tester,
    ) async {
      final router = _buildRouter();

      router.routeToStatic(Uri(path: '/does-not-exist'));
      await tester.pump();

      expect(
        () => router.routeToChildWhere((location) => location.id == _PathId.b),
        returnsNormally,
      );
      await tester.pump();

      expect(router.nullableData!.routeNodes, isEmpty);
      expect(router.nullableData!.uri.path, '/does-not-exist');
    });

    testWidgets('routeToChildWhere appends matching child stack', (
      tester,
    ) async {
      final router = _buildRouter();

      router.routeToStatic(Uri(path: '/a'));
      await tester.pump();
      expect(router.nullableData!.uri.path, '/a');

      router.routeToChildWhere((location) => location.id == _PathId.b);
      await tester.pump();
      expect(router.nullableData!.uri.path, '/a/b');
    });

    testWidgets('buildPageKey receives the current router data', (
      tester,
    ) async {
      var sawExpectedData = false;
      final keys = <Object, LocalKey>{};

      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _PathLocation(
            id: _PathId.root,
            path: '',
            children: [
              _PathLocation(
                id: _PathId.a,
                path: 'a',
                child: const Text('a'),
                pageKey: PageKey.custom((data) {
                  sawExpectedData =
                      data.uri.path == '/a/b' &&
                      data.leaf?.id == _PathId.b &&
                      data.routeNodes.any((it) => it.id == _PathId.a);
                  final key = ValueKey('${_PathId.a}:${data.uri.path}');
                  keys[_PathId.a] = key;
                  return key;
                }),
                children: [
                  _PathLocation(
                    id: _PathId.b,
                    path: 'b',
                    child: const Text('b'),
                    children: [],
                  ),
                ],
              ),
            ],
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
      );

      router.routeToStatic(Uri(path: '/a/b'));
      await tester.pump();

      expect(sawExpectedData, isTrue);
      expect(keys[_PathId.a], ValueKey('${_PathId.a}:/a/b'));
    });

    testWidgets('dsl buildPageKey receives the current router data', (
      tester,
    ) async {
      var sawExpectedData = false;
      LocalKey? pageKey;

      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _BuilderLocation(
            id: _Id.root,
            build: (builder, location) {
              builder.content = Content.widget(const Text('root'));
              builder.children = [
                _BuilderLocation(
                  id: _Id.a,
                  build: (builder, location) {
                    builder.pathLiteral('a');
                    builder.pageKey = PageKey.custom((data) {
                      sawExpectedData =
                          data.uri.path == '/a' && data.leaf?.id == _Id.a;
                      return ValueKey('dsl:${data.uri.path}');
                    });
                    builder.content = Content.widget(const Text('a'));
                    builder.page = (key, child) {
                      pageKey = key;
                      return MaterialPage<dynamic>(key: key, child: child);
                    };
                  },
                ),
              ];
            },
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
      );

      router.routeToStatic(Uri(path: '/a'));
      await tester.pump();

      expect(sawExpectedData, isTrue);
      expect(pageKey, const ValueKey('dsl:/a'));
    });

    testWidgets('path-like query identity resets the location child subtree', (
      tester,
    ) async {
      var initCount = 0;
      late DefaultQueryParam<String> mode;

      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _BuilderLocation(
            id: _Id.root,
            build: (builder, location) {
              builder.children = [
                _BuilderLocation(
                  id: _Id.a,
                  build: (builder, location) {
                    builder.pathLiteral('a');
                    mode = builder.defaultStringQueryParam(
                      'mode',
                      defaultValue: 'list',
                      identity: QueryParamIdentity.pathLike,
                    );
                    builder.page = (_, child) {
                      return MaterialPage<dynamic>(
                        key: const ValueKey('stable-page'),
                        child: child,
                      );
                    };
                    builder.content = Content.builder((context, data) {
                      return _InitCounter(
                        onInit: () => initCount += 1,
                        child: Text(data.param(mode)),
                      );
                    });
                  },
                ),
              ];
            },
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
      );

      await _pumpRouterApp(tester, router);
      router.routeToStatic(
        Uri(path: '/a', queryParameters: {'mode': 'grid'}),
      );
      await tester.pumpAndSettle();

      expect(find.text('grid'), findsOneWidget);
      expect(initCount, 1);

      router.routeToStatic(
        Uri(path: '/a', queryParameters: {'mode': 'detail'}),
      );
      await tester.pumpAndSettle();

      expect(find.text('detail'), findsOneWidget);
      expect(initCount, 2);
    });

    testWidgets('wrapPageChild wraps a location with current router data', (
      tester,
    ) async {
      var sawExpectedData = false;

      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _PathLocation(
            id: _PathId.root,
            path: '',
            children: [
              _PathLocation(
                id: _PathId.a,
                path: 'a',
                children: [
                  _PathLocation(
                    id: _PathId.b,
                    path: 'b',
                    child: const Text('b'),
                    children: [],
                  ),
                ],
              ),
            ],
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
        wrapPageChild: (context, node, data, child) {
          if (node.id == _PathId.b) {
            final inheritedData = WorkingRouterData.of(context);
            sawExpectedData =
                identical(inheritedData, data) &&
                data.uri.path == '/a/b' &&
                data.leaf?.id == _PathId.b;
          }
          return Column(
            children: [
              Text('wrapped ${node.id} at ${data.uri.path}'),
              child,
            ],
          );
        },
      );

      await _pumpApp(tester, router);
      router.routeToStatic(Uri(path: '/a/b'));
      await tester.pumpAndSettle();

      expect(sawExpectedData, isTrue);
      expect(find.text('wrapped ${_PathId.b} at /a/b'), findsOneWidget);
    });

    testWidgets('wrapPageChild wraps shell and overlay page children', (
      tester,
    ) async {
      late Shell shell;
      late _BuilderLocation details;
      late _BuilderOverlay overlay;
      final wrappedNodes = <RouteNode>{};
      var allWrappersSawCurrentData = true;

      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _BuilderLocation(
            id: _Id.root,
            build: (builder, location) {
              builder.children = [
                shell = Shell(
                  build: (builder, shell, _) {
                    builder.pathLiteral('shell');
                    builder.children = [
                      details = _BuilderLocation(
                        id: _Id.a,
                        build: (builder, location) {
                          builder.pathLiteral('details');
                          final showOverlay = builder.defaultBoolQueryParam(
                            'overlay',
                            defaultValue: false,
                          );
                          builder.content = Content.widget(
                            const Text('details'),
                          );
                          builder.overlays = [
                            overlay = _BuilderOverlay(
                              id: _overlaySearchId,
                              build: (builder, overlay) {
                                builder.conditions = [
                                  showOverlay.matches(true),
                                ];
                                builder.content = Content.widget(
                                  const Text('overlay'),
                                );
                              },
                            ),
                          ];
                        },
                      ),
                    ];
                  },
                ),
              ];
            },
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
        wrapPageChild: (context, node, data, child) {
          wrappedNodes.add(node);
          allWrappersSawCurrentData &=
              identical(WorkingRouterData.of(context), data) &&
              data.uri ==
                  Uri(
                    path: '/shell/details',
                    queryParameters: {'overlay': 'true'},
                  );
          return _WrappedRoutePageChild(
            node: node,
            data: data,
            child: child,
          );
        },
      );

      await _pumpApp(tester, router);
      router.routeToStatic(
        Uri(
          path: '/shell/details',
          queryParameters: {'overlay': 'true'},
        ),
      );
      await tester.pumpAndSettle();

      expect(allWrappersSawCurrentData, isTrue);
      expect(wrappedNodes, containsAll(<RouteNode>[shell, details, overlay]));
    });

    testWidgets('wrapPageChild wraps a shell location default page', (
      tester,
    ) async {
      late _BuilderShellLocation shellLocation;

      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _BuilderLocation(
            id: _Id.root,
            build: (builder, location) {
              builder.children = [
                shellLocation = _BuilderShellLocation(
                  build: (builder, location, _) {
                    builder.pathLiteral('shell');
                    builder.defaultContent = DefaultContent.widget(
                      const Text('default'),
                    );
                    builder.content = const Content.none();
                  },
                ),
              ];
            },
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
        wrapPageChild: (context, node, data, child) {
          return _WrappedRoutePageChild(
            node: node,
            data: data,
            child: child,
          );
        },
      );

      await _pumpApp(tester, router);
      router.routeToStatic(Uri(path: '/shell'));
      await tester.pumpAndSettle();

      final wrappers = tester
          .widgetList<_WrappedRoutePageChild>(
            find.byType(_WrappedRoutePageChild, skipOffstage: false),
          )
          .where((wrapper) => identical(wrapper.node, shellLocation));
      expect(wrappers, hasLength(2));
      expect(find.text('default'), findsOneWidget);
    });

    testWidgets('wrapPageChild wraps every multi-shell default page', (
      tester,
    ) async {
      late _BuilderMultiShellLocation multiShellLocation;

      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _BuilderLocation(
            id: _Id.root,
            build: (builder, location) {
              builder.children = [
                multiShellLocation = _BuilderMultiShellLocation(
                  build: (builder, location, contentSlot) {
                    builder.pathLiteral('dashboard');
                    final sideSlot = builder.slot(
                      defaultContent: DefaultContent.widget(
                        const Text('side-default'),
                      ),
                    );
                    builder.shellContent = MultiShellContent.builder((
                      context,
                      data,
                      slots,
                    ) {
                      return Column(
                        children: [
                          Expanded(child: slots.child(sideSlot)),
                          Expanded(child: slots.child(contentSlot)),
                        ],
                      );
                    });
                    builder.defaultContent = DefaultContent.widget(
                      const Text('content-default'),
                    );
                    builder.content = const Content.none();
                  },
                ),
              ];
            },
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
        wrapPageChild: (context, node, data, child) {
          return _WrappedRoutePageChild(
            node: node,
            data: data,
            child: child,
          );
        },
      );

      await _pumpApp(tester, router);
      router.routeToStatic(Uri(path: '/dashboard'));
      await tester.pumpAndSettle();

      final wrappers = tester
          .widgetList<_WrappedRoutePageChild>(
            find.byType(_WrappedRoutePageChild, skipOffstage: false),
          )
          .where((wrapper) => identical(wrapper.node, multiShellLocation));
      expect(wrappers, hasLength(3));
      expect(find.text('side-default'), findsOneWidget);
      expect(find.text('content-default'), findsOneWidget);
    });

    testWidgets('navigator maybePop syncs router back once', (tester) async {
      final router = _buildRouter();
      await _pumpApp(tester, router);

      router.routeToStatic(Uri(path: '/a/b'));
      await tester.pumpAndSettle();
      expect(router.nullableData!.uri.path, '/a/b');

      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      final didPop = await navigator.maybePop();
      await tester.pumpAndSettle();
      expect(didPop, true);
      expect(router.nullableData!.uri.path, '/a');
    });

    test('root back button dispatcher is stable', () {
      final router = _buildRouter();

      expect(
        identical(router.backButtonDispatcher, router.backButtonDispatcher),
        isTrue,
      );
    });

    testWidgets('system back closes root drawer before routing back', (
      tester,
    ) async {
      final scaffoldKey = GlobalKey<ScaffoldState>();
      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _PathLocation(
            id: _PathId.root,
            path: '',
            child: Scaffold(
              key: scaffoldKey,
              drawer: const Drawer(child: Text('drawer')),
              body: const Text('home'),
            ),
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
      );
      await _pumpApp(tester, router);
      expect(router.nullableData!.uri.path, '/');

      scaffoldKey.currentState!.openDrawer();
      await tester.pumpAndSettle();
      expect(scaffoldKey.currentState!.isDrawerOpen, isTrue);

      final didPop = await router.routerDelegate.popRoute();
      await tester.pumpAndSettle();

      expect(didPop, isTrue);
      expect(scaffoldKey.currentState!.isDrawerOpen, isFalse);
      expect(router.nullableData!.uri.path, '/');
      expect(find.text('home'), findsOneWidget);

      final didBubble = await router.routerDelegate.popRoute();
      await tester.pumpAndSettle();

      expect(didBubble, isFalse);
      expect(router.nullableData!.uri.path, '/');
    });

    testWidgets('system back closes ancestor drawer before nested route pop', (
      tester,
    ) async {
      final scaffoldKey = GlobalKey<ScaffoldState>();
      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _BuilderLocation(
            id: _Id.root,
            build: (builder, location) {
              builder.children = [
                _BuilderShellLocation(
                  build: (builder, location, _) {
                    builder.pathLiteral('shell');
                    builder.shellContent = ShellContent.builder((
                      context,
                      data,
                      child,
                    ) {
                      return Scaffold(
                        key: scaffoldKey,
                        drawer: const Drawer(child: Text('drawer')),
                        body: SizedBox(height: 120, child: child),
                      );
                    });
                    builder.content = Content.widget(const Text('shell-home'));
                    builder.children = [
                      _BuilderLocation(
                        id: _Id.a,
                        build: (builder, location) {
                          builder.pathLiteral('details');
                          builder.content = Content.widget(
                            const Text('details'),
                          );
                        },
                      ),
                    ];
                  },
                ),
              ];
            },
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
      );
      await _pumpApp(tester, router);
      router.routeToStatic(Uri(path: '/shell/details'));
      await tester.pumpAndSettle();
      expect(router.nullableData!.uri.path, '/shell/details');
      expect(find.text('details'), findsOneWidget);

      scaffoldKey.currentState!.openDrawer();
      await tester.pumpAndSettle();
      expect(scaffoldKey.currentState!.isDrawerOpen, isTrue);

      final didCloseDrawer = await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(didCloseDrawer, isTrue);
      expect(scaffoldKey.currentState!.isDrawerOpen, isFalse);
      expect(router.nullableData!.uri.path, '/shell/details');
      expect(find.text('details'), findsOneWidget);

      final didPopNestedRoute = await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(didPopNestedRoute, isTrue);
      expect(router.nullableData!.uri.path, '/shell');
      expect(find.text('details'), findsNothing);
      expect(find.text('shell-home'), findsOneWidget);
    });

    testWidgets(
      'late root cannot-pop notification keeps nested back handling enabled',
      (tester) async {
        final frameworkHandlesBack = <bool>[];
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
              frameworkHandlesBack.add(call.arguments as bool);
            }
            return null;
          },
        );
        addTearDown(() {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          );
        });
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          SystemChannels.lifecycle.name,
          const StringCodec().encodeMessage(
            'AppLifecycleState.resumed',
          ),
          (_) {},
        );

        final scaffoldKey = GlobalKey<ScaffoldState>();
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            Shell(
              build: (builder, shell, _) {
                builder.pathLiteral('accounts');
                builder.content = ShellContent.builder((context, data, child) {
                  return Scaffold(
                    key: scaffoldKey,
                    drawer: const Drawer(child: Text('drawer')),
                    body: SizedBox(height: 120, child: child),
                  );
                });
                builder.children = [
                  _BuilderScope(
                    build: (builder, scope) {
                      builder.pathLiteral('account');
                      builder.children = [
                        Shell(
                          build: (builder, shell, _) {
                            builder.children = [
                              _BuilderLocation(
                                id: _Id.a,
                                build: (builder, location) {
                                  builder.pathLiteral('dashboard');
                                  builder.content = Content.widget(
                                    const Text('dashboard'),
                                  );
                                },
                              ),
                            ];
                          },
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );
        await _pumpApp(tester, router);
        router.routeToStatic(Uri(path: '/accounts/account/dashboard'));
        await tester.pumpAndSettle();
        expect(frameworkHandlesBack.last, isTrue);

        final rootNavigator = tester.state<NavigatorState>(
          find.byType(Navigator).first,
        );
        const NavigationNotification(
          canHandlePop: false,
        ).dispatch(rootNavigator.context);
        await tester.pumpAndSettle();

        expect(frameworkHandlesBack.last, isTrue);

        scaffoldKey.currentState!.openDrawer();
        await tester.pumpAndSettle();

        expect(scaffoldKey.currentState!.isDrawerOpen, isTrue);
        expect(frameworkHandlesBack.last, isTrue);

        final didCloseDrawer = await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        expect(didCloseDrawer, isTrue);
        expect(scaffoldKey.currentState!.isDrawerOpen, isFalse);
        expect(router.nullableData!.uri.path, '/accounts/account/dashboard');
      },
    );

    testWidgets(
      'refresh rebuilds the location tree and rematches the current uri',
      (
        tester,
      ) async {
        var includeB = true;
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _PathLocation(
              id: _PathId.root,
              path: '',
              children: [
                _PathLocation(
                  id: _PathId.a,
                  path: 'a',
                  children: includeB
                      ? [
                          _PathLocation(id: _PathId.b, path: 'b', children: []),
                        ]
                      : const [],
                ),
              ],
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pump();
        expect(router.nullableData!.leaf?.id, _PathId.b);

        includeB = false;
        router.refresh();
        await tester.pump();

        expect(router.nullableData!.routeNodes, isEmpty);
        expect(router.nullableData!.uri.path, '/a/b');
      },
    );

    testWidgets(
      'refresh redirects a removed current route without exposing it',
      (tester) async {
        var includeB = true;
        var canLeaveCalls = 0;
        var afterLeaveCalls = 0;
        final seenCandidates = <IList<RouteNode>>[];
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _PathLocation(
              id: _PathId.root,
              path: '',
              children: [
                _PathLocation(
                  id: _PathId.a,
                  path: 'a',
                  children: includeB
                      ? [
                          _PathLocation(
                            id: _PathId.b,
                            path: 'b',
                            child: LocationObserver(
                              canLeave: () async {
                                canLeaveCalls += 1;
                                return false;
                              },
                              afterLeave: (_) {
                                afterLeaveCalls += 1;
                              },
                              child: const Text('b'),
                            ),
                            children: [],
                          ),
                        ]
                      : const [],
                ),
              ],
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
          resolveTransition: (_, transition) {
            if (transition.trigger == RouteTransitionTrigger.revalidation) {
              seenCandidates.add(transition.to.routeNodes);
              if (transition.to.routeNodes.isEmpty) {
                return RedirectTransition.toUri(
                  Uri(path: '/a'),
                  policy: RouteTransitionPolicy.mandatory,
                );
              }
            }
            return const AllowTransition();
          },
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();

        includeB = false;
        router.refresh();
        await tester.pumpAndSettle();

        expect(seenCandidates.first, isEmpty);
        expect(router.nullableData!.uri.path, '/a');
        expect(router.nullableData!.leaf?.id, _PathId.a);
        expect(canLeaveCalls, 0);
        expect(afterLeaveCalls, 1);
      },
    );

    testWidgets(
      'supports self-built locations below non-rendering parents',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _MigratingRootLocation(
              id: _MigratingId.root,
              children: [
                _SelfBuiltAccountLocation(id: _MigratingId.account),
              ],
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(
          Uri(path: '/accounts/42', queryParameters: {'tab': 'overview'}),
        );
        await tester.pumpAndSettle();

        expect(find.text('42:overview'), findsOneWidget);
      },
    );

    testWidgets(
      'scopes share query params with children without building pages',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderScope(
                    build: (builder, scope) {
                      final languageCode = builder.defaultStringQueryParam(
                        'languageCode',
                        defaultValue: 'en',
                      );
                      builder.children = [
                        _BuilderLocation(
                          id: _Id.a,
                          build: (builder, location) {
                            builder.pathLiteral('privacy');
                            builder.content = Content.builder((context, data) {
                              return Text(data.param(languageCode));
                            });
                          },
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(
          Uri(path: '/privacy', queryParameters: {'languageCode': 'de'}),
        );
        await tester.pumpAndSettle();
        expect(find.text('de'), findsOneWidget);

        router.routeToStatic(Uri(path: '/privacy'));
        await tester.pumpAndSettle();
        expect(find.text('en'), findsOneWidget);
      },
    );

    testWidgets(
      'navigator pop trims trailing scope and scope-owned path params',
      (tester) async {
        late PathParam<String> accountId;

        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderShellLocation(
                    build: (builder, location, routerKey) {
                      builder.pathLiteral('accounts');
                      builder.shellContent = const ShellContent.child();
                      builder.defaultContent = DefaultContent.widget(
                        const Text('accounts list'),
                      );
                      builder.children = [
                        _BuilderScope(
                          build: (builder, scope) {
                            accountId = builder.stringPathParam();
                            builder.children = [
                              _BuilderLocation(
                                id: _Id.a,
                                build: (builder, location) {
                                  builder.pathLiteral('login');
                                  builder.defaultStringQueryParam(
                                    'accountScopedTargetUri',
                                    defaultValue: '',
                                  );
                                  builder.content = Content.widget(
                                    const Text('login'),
                                  );
                                },
                              ),
                            ];
                          },
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(
          Uri(
            path: '/accounts/a1/login',
            queryParameters: {'accountScopedTargetUri': '/dashboard'},
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('login'), findsOneWidget);
        expect(router.nullableData!.param(accountId), 'a1');

        final loginNavigator = tester.state<NavigatorState>(
          find
              .ancestor(
                of: find.text('login'),
                matching: find.byType(Navigator),
              )
              .first,
        );
        final didPop = await loginNavigator.maybePop();
        await tester.pumpAndSettle();

        expect(didPop, true);
        expect(find.text('accounts list'), findsOneWidget);
        expect(router.nullableData!.routeNodes.last, isNot(isA<Scope>()));
        expect(
          router.nullableData!.paramOrNull(accountId.unboundParam),
          isNull,
        );
        expect(router.nullableData!.uri, Uri(path: '/accounts'));
      },
    );

    testWidgets('typed query writes omit default values', (tester) async {
      late QueryParam<String> languageCode;
      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _BuilderLocation(
            id: _Id.root,
            build: (builder, location) {
              builder.children = [
                _BuilderScope(
                  build: (builder, scope) {
                    languageCode = builder.defaultStringQueryParam(
                      'languageCode',
                      defaultValue: 'en',
                    );
                    builder.children = [
                      _BuilderLocation(
                        id: _Id.a,
                        build: (builder, location) {
                          builder.pathLiteral('privacy');
                          builder.content = Content.builder((context, data) {
                            return Text(data.param(languageCode));
                          });
                        },
                      ),
                    ];
                  },
                ),
              ];
            },
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
      );

      await _pumpRouterApp(tester, router);
      router.routeToId(
        _Id.a,
        writeQueryParameters: (nodes, query) {
          for (final node in nodes) {
            if (node.queryParameters.any(
              (it) => identical(it, languageCode),
            )) {
              query(node, languageCode, 'en');
            }
          }
        },
      );
      await tester.pumpAndSettle();

      expect(find.text('en'), findsOneWidget);
      expect(router.nullableData!.uri, Uri(path: '/privacy'));
      expect(router.nullableData!.queryParameters.isEmpty, true);

      router.routeToId(
        _Id.a,
        writeQueryParameters: (nodes, query) {
          for (final node in nodes) {
            if (node.queryParameters.any(
              (it) => identical(it, languageCode),
            )) {
              query(node, languageCode, 'de');
            }
          }
        },
      );
      await tester.pumpAndSettle();

      expect(find.text('de'), findsOneWidget);
      expect(
        router.nullableData!.uri,
        Uri(path: '/privacy', queryParameters: {'languageCode': 'de'}),
      );
      expect(router.nullableData!.queryParameters.unlock, {
        'languageCode': 'de',
      });

      router.routeToId(
        _Id.a,
        writeQueryParameters: (nodes, query) {
          for (final node in nodes) {
            if (node.queryParameters.any(
              (it) => identical(it, languageCode),
            )) {
              query(node, languageCode, 'en');
            }
          }
        },
      );
      await tester.pumpAndSettle();

      expect(find.text('en'), findsOneWidget);
      expect(router.nullableData!.uri, Uri(path: '/privacy'));
      expect(router.nullableData!.queryParameters.isEmpty, true);
    });

    testWidgets('shells share path and query params with children', (
      tester,
    ) async {
      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _BuilderLocation(
            id: _Id.root,
            build: (builder, location) {
              builder.children = [
                Shell(
                  build: (builder, shell, routerKey) {
                    builder.pathLiteral('accounts');
                    final accountId = builder.stringPathParam();
                    final tab = builder.defaultStringQueryParam(
                      'tab',
                      defaultValue: 'overview',
                    );
                    builder.children = [
                      _BuilderLocation(
                        id: _Id.b,
                        build: (builder, location) {
                          builder.pathLiteral('dashboard');
                          builder.content = Content.builder((context, data) {
                            return Text(
                              '${data.param(accountId)}:${data.param(tab)}',
                            );
                          });
                        },
                      ),
                    ];
                  },
                ),
              ];
            },
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
      );

      await _pumpRouterApp(tester, router);
      router.routeToStatic(
        Uri(
          path: '/accounts/42/dashboard',
          queryParameters: {'tab': 'billing'},
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('42:billing'), findsOneWidget);
      expect(router.nullableData!.uri.path, '/accounts/42/dashboard');
    });

    testWidgets(
      'shell locations render an outer shell page and an inner location page',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderShellLocation(
                    build: (builder, location, _) {
                      builder.pathLiteral('accounts');
                      final accountId = builder.stringPathParam();
                      builder.shellContent = ShellContent.builder((
                        context,
                        data,
                        child,
                      ) {
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text('shell'),
                            SizedBox(height: 80, child: child),
                          ],
                        );
                      });
                      builder.content = Content.builder((context, data) {
                        return Text('settings:${data.param(accountId)}');
                      });
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/accounts/42'));
        await tester.pumpAndSettle();

        expect(find.text('shell'), findsOneWidget);
        expect(find.text('settings:42'), findsOneWidget);
        expect(
          tester.widgetList<Navigator>(find.byType(Navigator)),
          hasLength(2),
        );
      },
    );

    testWidgets(
      'popping a shell location page removes its nested child locations',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderLocation(
                    id: _Id.a,
                    build: (builder, location) {
                      builder.pathLiteral('dashboard');
                      builder.content = Content.widget(
                        const Text('dashboard'),
                      );
                      builder.children = [
                        _BuilderShellLocation(
                          build: (builder, location, _) {
                            builder.pathLiteral('settings');
                            builder.shellContent = ShellContent.builder((
                              context,
                              data,
                              child,
                            ) {
                              return Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text('settings-shell'),
                                  SizedBox(height: 80, child: child),
                                ],
                              );
                            });
                            builder.content = Content.widget(
                              const Text('settings'),
                            );
                            builder.children = [
                              _BuilderLocation(
                                id: _Id.b,
                                build: (builder, location) {
                                  builder.pathLiteral('theme');
                                  builder.content = Content.widget(
                                    const Text('theme'),
                                  );
                                },
                              ),
                            ];
                          },
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/dashboard/settings/theme'));
        await tester.pumpAndSettle();

        expect(find.text('settings-shell'), findsOneWidget);
        expect(find.text('theme'), findsOneWidget);
        expect(
          router.nullableData!.uri,
          Uri(path: '/dashboard/settings/theme'),
        );

        final rootNavigator = tester.state<NavigatorState>(
          find
              .ancestor(
                of: find.text('settings-shell'),
                matching: find.byType(Navigator),
              )
              .first,
        );
        final didPop = await rootNavigator.maybePop();
        await tester.pumpAndSettle();

        expect(didPop, true);
        expect(find.text('dashboard'), findsOneWidget);
        expect(find.text('settings-shell'), findsNothing);
        expect(find.text('theme'), findsNothing);
        expect(router.nullableData!.uri, Uri(path: '/dashboard'));
      },
    );

    testWidgets('shell without matching child is treated as unresolved', (
      tester,
    ) async {
      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _BuilderLocation(
            id: _Id.root,
            build: (builder, location) {
              builder.children = [
                Shell(
                  build: (builder, shell, routerKey) {
                    builder.pathLiteral('accounts');
                    builder.stringPathParam();
                    builder.children = [
                      _BuilderLocation(
                        id: _Id.b,
                        build: (builder, location) {
                          builder.pathLiteral('dashboard');
                          builder.content = Content.widget(
                            const Text('dashboard'),
                          );
                        },
                      ),
                    ];
                  },
                ),
              ];
            },
          ),
        ],
        noContentWidget: const Text('no-content'),
      );

      await _pumpRouterApp(tester, router);
      router.routeToStatic(Uri(path: '/accounts/42'));
      await tester.pumpAndSettle();

      expect(find.text('no-content'), findsOneWidget);
      expect(router.nullableData!.routeNodes, isEmpty);
      expect(router.nullableData!.uri.path, '/accounts/42');
    });

    testWidgets(
      'shell renders default content when matched descendants use the parent navigator',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (rootRouterKey) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  Shell(
                    build: (builder, shell, routerKey) {
                      builder.pathLiteral('accounts');
                      final accountId = builder.stringPathParam();
                      builder.defaultContent = DefaultContent.builder((
                        context,
                        data,
                      ) {
                        return Text('default:${data.param(accountId)}');
                      });
                      builder.children = [
                        _BuilderLocation(
                          id: _Id.b,
                          parentRouterKey: rootRouterKey,
                          build: (builder, location) {
                            builder.pathLiteral('dashboard');
                            builder.content = Content.builder((context, data) {
                              return Text(
                                'dashboard:${data.param(accountId)}',
                              );
                            });
                          },
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/accounts/42/dashboard'));
        await tester.pumpAndSettle();

        expect(find.text('default:42', skipOffstage: false), findsOneWidget);
        expect(find.text('dashboard:42'), findsOneWidget);
        expect(
          tester.widgetList<Navigator>(
            find.byType(Navigator, skipOffstage: false),
          ),
          hasLength(2),
        );
      },
    );

    testWidgets('routeToId can write shell path parameters', (tester) async {
      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _BuilderLocation(
            id: _Id.root,
            build: (builder, location) {
              builder.children = [
                Shell(
                  build: (builder, shell, routerKey) {
                    builder.pathLiteral('accounts');
                    final accountId = builder.stringPathParam();
                    builder.children = [
                      _BuilderLocation(
                        id: _Id.b,
                        build: (builder, location) {
                          builder.pathLiteral('dashboard');
                          builder.content = Content.builder((context, data) {
                            return Text(data.param(accountId));
                          });
                        },
                      ),
                    ];
                  },
                ),
              ];
            },
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
      );

      await _pumpRouterApp(tester, router);
      router.routeToId(
        _Id.b,
        writePathParameters: (nodes, path) {
          for (final node in nodes) {
            if (node is Shell) {
              path(node, node.pathParameters.single as PathParam<String>, '42');
            }
          }
        },
      );
      await tester.pumpAndSettle();

      expect(router.nullableData!.uri.path, '/accounts/42/dashboard');
      expect(find.text('42'), findsOneWidget);
    });

    testWidgets(
      'bindParam supports reusable unbound params with nullable outer access',
      (tester) async {
        const accountId = UnboundPathParam<String>(StringRouteParamCodec());
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderLocation(
                    id: _Id.a,
                    build: (builder, location) {
                      builder.pathLiteral('accounts');
                      final boundAccountId = builder.bindParam(accountId);
                      builder.children = [
                        _BuilderLocation(
                          id: _Id.b,
                          build: (builder, location) {
                            builder.pathLiteral('dashboard');
                            builder.content = Content.builder((context, data) {
                              return Text(
                                '${data.param(boundAccountId)}:${data.paramOrNull(accountId)}',
                              );
                            });
                          },
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri.parse('/accounts/42/dashboard'));
        await tester.pumpAndSettle();

        expect(find.text('42:42'), findsOneWidget);
      },
    );

    testWidgets('enabled shell throws when matched children are routed to root', (
      tester,
    ) async {
      final router = WorkingRouter(
        buildRouteNodes: (rootRouterKey) => [
          _BuilderLocation(
            id: _Id.root,
            build: (builder, location) {
              builder.children = [
                Shell(
                  build: (builder, shell, routerKey) {
                    builder.pathLiteral('accounts');
                    final accountId = builder.stringPathParam();
                    builder.children = [
                      _BuilderLocation(
                        id: _Id.b,
                        parentRouterKey: rootRouterKey,
                        build: (builder, location) {
                          builder.pathLiteral('dashboard');
                          builder.content = Content.builder((context, data) {
                            return Text(data.param(accountId));
                          });
                        },
                      ),
                    ];
                  },
                ),
              ];
            },
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
      );

      await _pumpRouterApp(tester, router);
      router.routeToStatic(Uri(path: '/accounts/42/dashboard'));
      await tester.pump();

      expect(
        tester.takeException(),
        isA<StateError>().having(
          (it) => it.message,
          'message',
          allOf([
            contains('Enabled shell Shell'),
            contains(
              'has matched descendants, but none are assigned to its routerKey.',
            ),
          ]),
        ),
      );
    });

    testWidgets(
      'enabled shell renders matched shell location with default content',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  Shell(
                    build: (builder, shell, _) {
                      builder.pathLiteral('accounts');
                      final accountId = builder.stringPathParam();
                      builder.content = ShellContent.builder((
                        context,
                        data,
                        child,
                      ) {
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('account:${data.param(accountId)}'),
                            SizedBox(height: 160, child: child),
                          ],
                        );
                      });
                      builder.children = [
                        _BuilderShellLocation(
                          build: (builder, location, _) {
                            builder.pathLiteral('notice-board');
                            builder.shellContent = ShellContent.builder((
                              context,
                              data,
                              child,
                            ) {
                              return Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text('notice-shell'),
                                  SizedBox(height: 80, child: child),
                                ],
                              );
                            });
                            builder.defaultContent = DefaultContent.widget(
                              const Text('select-notice'),
                            );
                            builder.content = const Content.none();
                          },
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/accounts/42/notice-board'));
        await tester.pumpAndSettle();

        expect(find.text('account:42'), findsOneWidget);
        expect(find.text('notice-shell'), findsOneWidget);
        expect(find.text('select-notice'), findsOneWidget);
        expect(
          tester.widgetList<Navigator>(find.byType(Navigator)),
          hasLength(3),
        );
      },
    );

    testWidgets(
      'enabled shell renders matched multi shell location content default',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  Shell(
                    build: (builder, shell, _) {
                      builder.pathLiteral('accounts');
                      final accountId = builder.stringPathParam();
                      builder.content = ShellContent.builder((
                        context,
                        data,
                        child,
                      ) {
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('account:${data.param(accountId)}'),
                            SizedBox(height: 160, child: child),
                          ],
                        );
                      });
                      builder.children = [
                        _BuilderMultiShellLocation(
                          build: (builder, location, contentSlot) {
                            builder.pathLiteral('notice-board');
                            builder.shellContent = MultiShellContent.builder((
                              context,
                              data,
                              slots,
                            ) {
                              return Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text('notice-shell'),
                                  SizedBox(
                                    height: 80,
                                    child: slots.child(contentSlot),
                                  ),
                                ],
                              );
                            });
                            builder.defaultContent = DefaultContent.widget(
                              const Text('select-notice'),
                            );
                            builder.content = const Content.none();
                          },
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/accounts/42/notice-board'));
        await tester.pumpAndSettle();

        expect(find.text('account:42'), findsOneWidget);
        expect(find.text('notice-shell'), findsOneWidget);
        expect(find.text('select-notice'), findsOneWidget);
        expect(
          tester.widgetList<Navigator>(find.byType(Navigator)),
          hasLength(3),
        );
      },
    );

    testWidgets(
      'disabled shell routes implicit and explicit shell children to parent navigator',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  Shell(
                    navigatorEnabled: false,
                    build: (builder, shell, routerKey) {
                      builder.pathLiteral('accounts');
                      final accountId = builder.stringPathParam();
                      builder.children = [
                        _BuilderLocation(
                          id: _Id.b,
                          build: (builder, location) {
                            builder.pathLiteral('dashboard');
                            builder.content = Content.builder((context, data) {
                              return Text(
                                'dashboard:${data.param(accountId)}',
                              );
                            });
                          },
                        ),
                        _BuilderLocation(
                          id: _Id.c,
                          parentRouterKey: routerKey,
                          build: (builder, location) {
                            builder.pathLiteral('details');
                            builder.content = Content.builder((context, data) {
                              return Text(
                                'details:${data.param(accountId)}',
                              );
                            });
                          },
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/accounts/42/details'));
        await tester.pumpAndSettle();

        expect(find.text('details:42'), findsOneWidget);
        expect(
          tester.widgetList<Navigator>(find.byType(Navigator)),
          hasLength(1),
        );
      },
    );

    testWidgets(
      'disabled shell location renders on parent navigator and aliases its router key',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderShellLocation(
                    navigatorEnabled: false,
                    build: (builder, location, routerKey) {
                      builder.pathLiteral('accounts');
                      final accountId = builder.stringPathParam();
                      builder.content = Content.builder((context, data) {
                        return Text('settings:${data.param(accountId)}');
                      });
                      builder.children = [
                        _BuilderLocation(
                          id: _Id.c,
                          parentRouterKey: routerKey,
                          build: (builder, location) {
                            builder.pathLiteral('details');
                            builder.content = Content.builder((context, data) {
                              return Text(
                                'details:${data.param(accountId)}',
                              );
                            });
                          },
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/accounts/42'));
        await tester.pumpAndSettle();

        expect(find.text('settings:42'), findsOneWidget);
        expect(
          tester.widgetList<Navigator>(find.byType(Navigator)),
          hasLength(1),
        );

        router.routeToStatic(Uri(path: '/accounts/42/details'));
        await tester.pumpAndSettle();

        expect(find.text('details:42'), findsOneWidget);
        expect(
          tester.widgetList<Navigator>(find.byType(Navigator)),
          hasLength(1),
        );
      },
    );

    testWidgets(
      'shell location supports Content.none when default content is configured',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderShellLocation(
                    build: (builder, location, routerKey) {
                      builder.pathLiteral('accounts');
                      final accountId = builder.stringPathParam();
                      builder.shellContent = ShellContent.builder((
                        context,
                        data,
                        child,
                      ) {
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text('shell'),
                            SizedBox(height: 80, child: child),
                          ],
                        );
                      });
                      builder.defaultContent = DefaultContent.builder((
                        context,
                        data,
                      ) {
                        return Text('placeholder:${data.param(accountId)}');
                      });
                      builder.content = const Content.none();
                      builder.children = [
                        _BuilderLocation(
                          id: _Id.c,
                          parentRouterKey: routerKey,
                          build: (builder, location) {
                            builder.pathLiteral('details');
                            builder.content = Content.builder((context, data) {
                              return Text(
                                'details:${data.param(accountId)}',
                              );
                            });
                          },
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/accounts/42'));
        await tester.pumpAndSettle();

        expect(find.text('shell'), findsOneWidget);
        expect(find.text('placeholder:42'), findsOneWidget);
        expect(
          tester.widgetList<Navigator>(find.byType(Navigator)),
          hasLength(2),
        );
      },
    );

    testWidgets(
      'multi shell location renders sibling slot and content navigators',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderMultiShellLocation(
                    build: (builder, location, contentSlot) {
                      builder.pathLiteral('chat');
                      final leftSlot = builder.slot(debugLabel: 'left');
                      builder.shellContent = MultiShellContent.builder((
                        context,
                        data,
                        slots,
                      ) {
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              height: 80,
                              child: slots.child(leftSlot),
                            ),
                            SizedBox(
                              height: 80,
                              child: slots.child(contentSlot),
                            ),
                          ],
                        );
                      });
                      builder.content = Content.widget(const Text('empty'));
                      builder.children = [
                        _BuilderLocation(
                          id: _Id.b,
                          parentRouterKey: leftSlot.routerKey,
                          build: (builder, location) {
                            builder.pathLiteral('search');
                            builder.content = Content.widget(
                              const Text('search'),
                            );
                            builder.children = [
                              _BuilderLocation(
                                id: _Id.c,
                                parentRouterKey: contentSlot.routerKey,
                                build: (builder, location) {
                                  builder.pathLiteral('detail');
                                  builder.content = Content.widget(
                                    const Text('detail'),
                                  );
                                },
                              ),
                            ];
                          },
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/chat/search/detail'));
        await tester.pumpAndSettle();

        expect(find.text('search'), findsOneWidget);
        expect(find.text('detail'), findsOneWidget);
        expect(
          tester.widgetList<Navigator>(find.byType(Navigator)),
          hasLength(3),
        );
      },
    );

    testWidgets(
      'multi shell renders sibling slots',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderMultiShell(
                    build: (builder, shell) {
                      builder.pathLiteral('chat');
                      final leftSlot = builder.slot(debugLabel: 'left');
                      final detailSlot = builder.slot(debugLabel: 'detail');
                      builder.content = MultiShellContent.builder((
                        context,
                        data,
                        slots,
                      ) {
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              height: 80,
                              child: slots.child(leftSlot),
                            ),
                            SizedBox(
                              height: 80,
                              child: slots.child(detailSlot),
                            ),
                          ],
                        );
                      });
                      builder.children = [
                        _BuilderLocation(
                          id: _Id.b,
                          parentRouterKey: leftSlot.routerKey,
                          build: (builder, location) {
                            builder.pathLiteral('search');
                            builder.content = Content.widget(
                              const Text('search'),
                            );
                            builder.children = [
                              _BuilderLocation(
                                id: _Id.c,
                                parentRouterKey: detailSlot.routerKey,
                                build: (builder, location) {
                                  builder.pathLiteral('detail');
                                  builder.content = Content.widget(
                                    const Text('detail'),
                                  );
                                },
                              ),
                            ];
                          },
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/chat/search/detail'));
        await tester.pumpAndSettle();

        expect(find.text('search'), findsOneWidget);
        expect(find.text('detail'), findsOneWidget);
        expect(
          tester.widgetList<Navigator>(find.byType(Navigator)),
          hasLength(3),
        );
      },
    );

    testWidgets(
      'disabled multi shell location aliases content and slot navigators to the parent navigator',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderMultiShellLocation(
                    navigatorEnabled: false,
                    build: (builder, location, contentSlot) {
                      builder.pathLiteral('chat');
                      final leftSlot = builder.slot(debugLabel: 'left');
                      builder.shellContent = MultiShellContent.builder((
                        context,
                        data,
                        slots,
                      ) {
                        return Row(
                          children: [
                            Expanded(child: slots.child(leftSlot)),
                            Expanded(child: slots.child(contentSlot)),
                          ],
                        );
                      });
                      builder.content = Content.widget(const Text('empty'));
                      builder.children = [
                        _BuilderLocation(
                          id: _Id.b,
                          parentRouterKey: leftSlot.routerKey,
                          build: (builder, location) {
                            builder.pathLiteral('search');
                            builder.content = Content.widget(
                              const Text('search'),
                            );
                            builder.children = [
                              _BuilderLocation(
                                id: _Id.c,
                                parentRouterKey: contentSlot.routerKey,
                                build: (builder, location) {
                                  builder.pathLiteral('detail');
                                  builder.content = Content.widget(
                                    const Text('detail'),
                                  );
                                },
                              ),
                            ];
                          },
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/chat/search/detail'));
        await tester.pumpAndSettle();

        expect(find.text('detail'), findsOneWidget);
        expect(
          tester.widgetList<Navigator>(find.byType(Navigator)),
          hasLength(1),
        );
      },
    );

    testWidgets(
      'disabled multi shell aliases slot navigators to the parent navigator',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderMultiShell(
                    navigatorEnabled: false,
                    build: (builder, shell) {
                      builder.pathLiteral('chat');
                      final leftSlot = builder.slot(debugLabel: 'left');
                      final detailSlot = builder.slot(debugLabel: 'detail');
                      builder.content = MultiShellContent.builder((
                        context,
                        data,
                        slots,
                      ) {
                        return Row(
                          children: [
                            Expanded(child: slots.child(leftSlot)),
                            Expanded(child: slots.child(detailSlot)),
                          ],
                        );
                      });
                      builder.children = [
                        _BuilderLocation(
                          id: _Id.b,
                          parentRouterKey: leftSlot.routerKey,
                          build: (builder, location) {
                            builder.pathLiteral('search');
                            builder.content = Content.widget(
                              const Text('search'),
                            );
                            builder.children = [
                              _BuilderLocation(
                                id: _Id.c,
                                parentRouterKey: detailSlot.routerKey,
                                build: (builder, location) {
                                  builder.pathLiteral('detail');
                                  builder.content = Content.widget(
                                    const Text('detail'),
                                  );
                                },
                              ),
                            ];
                          },
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/chat/search/detail'));
        await tester.pumpAndSettle();

        expect(find.text('detail'), findsOneWidget);
        expect(
          tester.widgetList<Navigator>(find.byType(Navigator)),
          hasLength(1),
        );
      },
    );

    testWidgets(
      'multi shell renders default content for enabled slot without routed content',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderMultiShell(
                    build: (builder, shell) {
                      builder.pathLiteral('chat');
                      final leftSlot = builder.slot(
                        debugLabel: 'left',
                        defaultContent: DefaultContent.widget(
                          const Text('default-list'),
                        ),
                      );
                      final detailSlot = builder.slot(debugLabel: 'detail');
                      builder.content = MultiShellContent.builder((
                        context,
                        data,
                        slots,
                      ) {
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              height: 80,
                              child: slots.child(leftSlot),
                            ),
                            SizedBox(
                              height: 80,
                              child: slots.child(detailSlot),
                            ),
                          ],
                        );
                      });
                      builder.children = [
                        _BuilderLocation(
                          id: _Id.b,
                          parentRouterKey: detailSlot.routerKey,
                          build: (builder, location) {
                            builder.pathLiteral('detail');
                            builder.content = Content.widget(
                              const Text('detail'),
                            );
                          },
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/chat/detail'));
        await tester.pumpAndSettle();

        expect(find.text('default-list'), findsOneWidget);
        expect(find.text('detail'), findsOneWidget);
        expect(
          tester.widgetList<Navigator>(find.byType(Navigator)),
          hasLength(3),
        );
      },
    );

    testWidgets(
      'multi shell location renders default content for enabled extra slot without routed content',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderMultiShellLocation(
                    build: (builder, location, contentSlot) {
                      builder.pathLiteral('chat');
                      final leftSlot = builder.slot(
                        debugLabel: 'left',
                        defaultContent: DefaultContent.widget(
                          const Text('default-list'),
                        ),
                      );
                      builder.shellContent = MultiShellContent.builder((
                        context,
                        data,
                        slots,
                      ) {
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              height: 80,
                              child: slots.child(leftSlot),
                            ),
                            SizedBox(
                              height: 80,
                              child: slots.child(contentSlot),
                            ),
                          ],
                        );
                      });
                      builder.content = Content.widget(const Text('detail'));
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/chat'));
        await tester.pumpAndSettle();

        expect(find.text('default-list'), findsOneWidget);
        expect(find.text('detail'), findsOneWidget);
        expect(
          tester.widgetList<Navigator>(find.byType(Navigator)),
          hasLength(3),
        );
      },
    );

    testWidgets(
      'multi shell location supports Content.none with default content for the content slot',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderMultiShellLocation(
                    build: (builder, location, contentSlot) {
                      builder.pathLiteral('chat');
                      final leftSlot = builder.slot(
                        debugLabel: 'left',
                        defaultContent: DefaultContent.widget(
                          const Text('default-list'),
                        ),
                      );
                      builder.shellContent = MultiShellContent.builder((
                        context,
                        data,
                        slots,
                      ) {
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              height: 80,
                              child: slots.child(leftSlot),
                            ),
                            SizedBox(
                              height: 80,
                              child: slots.child(contentSlot),
                            ),
                          ],
                        );
                      });
                      builder.defaultContent = DefaultContent.widget(
                        const Text('placeholder'),
                      );
                      builder.content = const Content.none();
                      builder.page = (key, child) {
                        return MaterialPage<dynamic>(
                          key: key,
                          child: child,
                        );
                      };
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/chat'));
        await tester.pumpAndSettle();

        expect(find.text('default-list'), findsOneWidget);
        expect(find.text('placeholder'), findsOneWidget);
        expect(
          tester.widgetList<Navigator>(find.byType(Navigator)),
          hasLength(3),
        );
      },
    );

    test(
      'page without content reports route context and assignment stack',
      () {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.pathLiteral('chat');
                builder.page = (key, child) {
                  return MaterialPage<dynamic>(
                    key: key,
                    child: child,
                  );
                };
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        Object? thrownError;
        StackTrace? thrownStackTrace;
        try {
          router.routeToStatic(Uri(path: '/chat'));
        } catch (error, stackTrace) {
          thrownError = error;
          thrownStackTrace = stackTrace;
        }

        expect(
          thrownError,
          isA<StateError>().having(
            (it) => it.message,
            'message',
            allOf([
              contains(
                'LocationBuilder page was configured without content.',
              ),
              contains('node: _BuilderLocation'),
              contains('builder: LocationBuilder'),
              contains('node-local path: /chat'),
              contains('Content.none'),
            ]),
          ),
        );
        expect(
          thrownStackTrace.toString().split('\n').first,
          contains('LocationBuilder.page='),
        );
      },
    );

    testWidgets(
      'multi shell slot keeps the same navigator between default and routed pages',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderMultiShellLocation(
                    build: (builder, location, contentSlot) {
                      builder.pathLiteral('chat');
                      final leftSlot = builder.slot(
                        debugLabel: 'left',
                        defaultContent: DefaultContent.widget(
                          const Text('default-list'),
                        ),
                      );
                      builder.shellContent = MultiShellContent.builder((
                        context,
                        data,
                        slots,
                      ) {
                        return Row(
                          children: [
                            Expanded(child: slots.child(leftSlot)),
                            Expanded(child: slots.child(contentSlot)),
                          ],
                        );
                      });
                      builder.content = Content.widget(
                        const Text('detail-root'),
                      );
                      builder.children = [
                        _BuilderLocation(
                          id: _Id.b,
                          parentRouterKey: leftSlot.routerKey,
                          build: (builder, location) {
                            builder.pathLiteral('search');
                            builder.content = Content.widget(
                              const Text('search'),
                            );
                          },
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/chat'));
        await tester.pumpAndSettle();

        final defaultNavigatorFinder = find.ancestor(
          of: find.text('default-list'),
          matching: find.byType(Navigator),
        );
        final defaultNavigatorState = tester.state<NavigatorState>(
          defaultNavigatorFinder.first,
        );

        router.routeToStatic(Uri(path: '/chat/search'));
        await tester.pumpAndSettle();

        final searchNavigatorFinder = find.ancestor(
          of: find.text('search'),
          matching: find.byType(Navigator),
        );
        final searchNavigatorState = tester.state<NavigatorState>(
          searchNavigatorFinder.first,
        );

        expect(identical(searchNavigatorState, defaultNavigatorState), isTrue);
      },
    );

    testWidgets(
      'multi shell throws when enabled slot has neither routed content nor default',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderMultiShell(
                    build: (builder, shell) {
                      builder.pathLiteral('chat');
                      final leftSlot = builder.slot(debugLabel: 'left');
                      final detailSlot = builder.slot(debugLabel: 'detail');
                      builder.content = MultiShellContent.builder((
                        context,
                        data,
                        slots,
                      ) {
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              height: 80,
                              child: slots.child(leftSlot),
                            ),
                            SizedBox(
                              height: 80,
                              child: slots.child(detailSlot),
                            ),
                          ],
                        );
                      });
                      builder.children = [
                        _BuilderLocation(
                          id: _Id.b,
                          parentRouterKey: detailSlot.routerKey,
                          build: (builder, location) {
                            builder.pathLiteral('detail');
                            builder.content = Content.widget(
                              const Text('detail'),
                            );
                          },
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/chat/detail'));
        await tester.pump();

        expect(
          tester.takeException(),
          isA<StateError>().having(
            (it) => it.message,
            'message',
            contains(
              'Enabled slot MultiShellSlot(left) has neither routed content nor default content.',
            ),
          ),
        );
      },
    );

    testWidgets(
      'childOrNull returns null for disabled slot',
      (tester) async {
        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderMultiShellLocation(
                    build: (builder, location, contentSlot) {
                      builder.pathLiteral('chat');
                      final leftSlot = builder.slot(
                        debugLabel: 'left',
                        navigatorEnabled: false,
                      );
                      builder.shellContent = MultiShellContent.builder((
                        context,
                        data,
                        slots,
                      ) {
                        final leftChild = slots.childOrNull(leftSlot);
                        return Row(
                          children: [
                            if (leftChild != null) Expanded(child: leftChild),
                            Expanded(child: slots.child(contentSlot)),
                          ],
                        );
                      });
                      builder.content = Content.widget(const Text('detail'));
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/chat'));
        await tester.pumpAndSettle();

        expect(find.text('detail'), findsOneWidget);
        expect(find.byType(Expanded), findsOneWidget);
      },
    );

    testWidgets('query overlay renders in slot and preserves primary content', (
      tester,
    ) async {
      late _BuilderMultiShellLocation chat;
      late _BuilderOverlay search;
      late _ChannelLocation channel;

      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _BuilderLocation(
            id: _Id.root,
            build: (builder, location) {
              builder.children = [
                chat = _BuilderMultiShellLocation(
                  build: (builder, location, contentSlot) {
                    builder.pathLiteral('chat');
                    final chatDisplay = builder.defaultStringQueryParam(
                      'chatDisplay',
                      defaultValue: 'list',
                    );
                    final searchScope = builder.defaultStringQueryParam(
                      'searchScope',
                      defaultValue: 'local',
                    );
                    final leftSlot = builder.slot(
                      debugLabel: 'left',
                      defaultContent: DefaultContent.widget(
                        const Text('list'),
                      ),
                    );
                    builder.shellContent = MultiShellContent.builder((
                      context,
                      data,
                      slots,
                    ) {
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(height: 80, child: slots.child(leftSlot)),
                          SizedBox(
                            height: 80,
                            child: slots.child(contentSlot),
                          ),
                        ],
                      );
                    });
                    builder.content = Content.widget(const Text('empty'));
                    builder.overlays = [
                      search = _BuilderOverlay(
                        id: _overlaySearchId,
                        parentRouterKey: leftSlot.routerKey,
                        build: (builder, location) {
                          builder.conditions = [
                            chatDisplay.matches('search'),
                            searchScope.matches('global'),
                          ];
                          builder.content = Content.builder((context, data) {
                            return TextButton(
                              onPressed: () {
                                WorkingRouter.of(context).routeBack();
                              },
                              child: const Text('search'),
                            );
                          });
                        },
                      ),
                    ];
                    channel = _ChannelLocation(
                      parentRouterKey: contentSlot.routerKey,
                    );
                    builder.children = [channel];
                  },
                ),
              ];
            },
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
      );

      await _pumpRouterApp(tester, router);
      router.routeToStatic(Uri(path: '/chat/channel/42'));
      await tester.pumpAndSettle();

      expect(find.text('list'), findsOneWidget);
      expect(find.text('channel:42'), findsOneWidget);
      expect(find.text('search'), findsNothing);
      expect(router.nullableData!.uri, Uri(path: '/chat/channel/42'));

      router.routeTo(
        OverlayRouteTarget(
          owner: chat,
          overlay: search,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('search'), findsOneWidget);
      expect(find.text('channel:42'), findsOneWidget);
      expect(router.nullableData!.leaf, same(channel));
      expect(
        router.nullableData!.isMatched(
          (node) => node is _BuilderOverlay && identical(node, search),
        ),
        isTrue,
      );
      expect(router.nullableData!.leaf, isNot(same(search)));
      expect(
        router.nullableData!.uri,
        Uri(
          path: '/chat/channel/42',
          queryParameters: {
            'chatDisplay': 'search',
            'searchScope': 'global',
          },
        ),
      );
      final searchUri = router.nullableConfiguration!.uri;

      router.routeTo(
        ChildRouteTarget(
          start: chat,
          resolveChildPathNodes: () => <RouteNode>[channel].toIList(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('list'), findsNothing);
      expect(find.text('search'), findsOneWidget);
      expect(find.text('channel:42'), findsOneWidget);
      expect(router.nullableData!.uri, searchUri);

      router.routeToStatic(searchUri);
      await tester.pumpAndSettle();

      await tester.tap(find.text('search'));
      await tester.pumpAndSettle();

      expect(find.text('list'), findsOneWidget);
      expect(find.text('search'), findsNothing);
      expect(find.text('channel:42'), findsOneWidget);
      expect(router.nullableData!.uri, Uri(path: '/chat/channel/42'));

      router.routeToStatic(searchUri);
      await tester.pumpAndSettle();

      expect(find.text('search'), findsOneWidget);
      expect(find.text('channel:42'), findsOneWidget);
      expect(
        router.nullableData!.uri,
        Uri(
          path: '/chat/channel/42',
          queryParameters: {
            'chatDisplay': 'search',
            'searchScope': 'global',
          },
        ),
      );

      final contentNavigator = tester.state<NavigatorState>(
        find
            .ancestor(
              of: find.text('channel:42'),
              matching: find.byType(Navigator),
            )
            .first,
      );
      final didPopContent = await contentNavigator.maybePop();
      await tester.pumpAndSettle();

      expect(didPopContent, true);
      expect(find.text('search'), findsOneWidget);
      expect(find.text('channel:42'), findsNothing);
      expect(
        router.nullableData!.uri,
        Uri(
          path: '/chat',
          queryParameters: {
            'chatDisplay': 'search',
            'searchScope': 'global',
          },
        ),
      );

      router.routeToStatic(searchUri);
      await tester.pumpAndSettle();

      final searchNavigator = tester.state<NavigatorState>(
        find
            .ancestor(of: find.text('search'), matching: find.byType(Navigator))
            .first,
      );
      final didPop = await searchNavigator.maybePop();
      await tester.pumpAndSettle();

      expect(didPop, true);
      expect(find.text('list'), findsOneWidget);
      expect(find.text('search'), findsNothing);
      expect(find.text('channel:42'), findsOneWidget);
      expect(router.nullableData!.uri, Uri(path: '/chat/channel/42'));
    });

    testWidgets(
      'nested default slot uses refreshed route nodes for child targets',
      (tester) async {
        late _BuilderLocation channel;
        var resolveChildPathNodesCalls = 0;

        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderMultiShellLocation(
                    build: (builder, location, contentSlot) {
                      builder.pathLiteral('chat');
                      final leftSlot = builder.slot(
                        debugLabel: 'left',
                        defaultContent: DefaultContent.builder((
                          context,
                          data,
                        ) {
                          return TextButton(
                            onPressed: () {
                              WorkingRouter.of(context).routeTo(
                                ChildRouteTarget(
                                  start: location,
                                  resolveChildPathNodes: () {
                                    resolveChildPathNodesCalls += 1;
                                    return resolveExactChildRouteNodes(
                                      location,
                                      [(node) => identical(node, channel)],
                                    );
                                  },
                                ),
                              );
                            },
                            child: const Text('open channel'),
                          );
                        }),
                      );
                      builder.shellContent = MultiShellContent.builder((
                        context,
                        data,
                        slots,
                      ) {
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(height: 80, child: slots.child(leftSlot)),
                            SizedBox(
                              height: 80,
                              child: slots.child(contentSlot),
                            ),
                          ],
                        );
                      });
                      builder.content = Content.widget(const Text('empty'));
                      channel = _BuilderLocation(
                        id: _Id.b,
                        parentRouterKey: contentSlot.routerKey,
                        build: (builder, location) {
                          builder.pathLiteral('channel');
                          builder.content = Content.widget(
                            const Text('channel'),
                          );
                        },
                      );
                      builder.children = [channel];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/chat'));
        await tester.pumpAndSettle();

        router.refresh();
        await tester.pumpAndSettle();

        await tester.tap(find.text('open channel'));
        await tester.pumpAndSettle();

        expect(resolveChildPathNodesCalls, 1);
        expect(find.text('channel'), findsOneWidget);
        expect(router.nullableData!.uri, Uri(path: '/chat/channel'));
      },
    );

    testWidgets('child target throws for stale start node after refresh', (
      tester,
    ) async {
      late _BuilderLocation chat;
      late _BuilderLocation channel;

      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _BuilderLocation(
            id: _Id.root,
            build: (builder, location) {
              builder.children = [
                chat = _BuilderLocation(
                  id: _Id.a,
                  build: (builder, location) {
                    builder.pathLiteral('chat');
                    builder.content = Content.widget(const Text('chat'));
                    channel = _BuilderLocation(
                      id: _Id.b,
                      build: (builder, location) {
                        builder.pathLiteral('channel');
                        builder.content = Content.widget(
                          const Text('channel'),
                        );
                      },
                    );
                    builder.children = [channel];
                  },
                ),
              ];
            },
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
      );

      await _pumpRouterApp(tester, router);
      router.routeToStatic(Uri(path: '/chat'));
      await tester.pumpAndSettle();
      final staleChat = chat;
      final staleChannel = channel;

      router.refresh();
      await tester.pumpAndSettle();

      expect(
        () => router.routeTo(
          ChildRouteTarget(
            start: staleChat,
            resolveChildPathNodes: () => <RouteNode>[staleChannel].toIList(),
          ),
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            allOf(
              contains('Cannot route to ChildRouteTarget'),
              contains('not part of the current route-node tree'),
            ),
          ),
        ),
      );
    });

    testWidgets(
      'hidden route is matchable from url but omitted from generated uri',
      (tester) async {
        late _BuilderLocation chat;
        late _BuilderLocation dialog;

        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  chat = _BuilderLocation(
                    id: _Id.a,
                    build: (builder, location) {
                      builder.pathLiteral('chat');
                      builder.content = Content.widget(const Text('chat'));
                      builder.children = [
                        dialog = _BuilderLocation(
                          id: _Id.b,
                          build: (builder, location) {
                            builder.pathVisibility = UriVisibility.hidden;
                            builder.pathLiteral('dialog');
                            builder.content = Content.widget(
                              const Text('dialog'),
                            );
                          },
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/chat'));
        await tester.pumpAndSettle();

        router.routeTo(
          ChildRouteTarget(
            start: chat,
            resolveChildPathNodes: () => <RouteNode>[dialog].toIList(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('dialog'), findsOneWidget);
        expect(router.nullableData!.uri.path, '/chat');
        final dialogRouteInformation = router.routeInformationParser!
            .restoreRouteInformation(
              router.routerDelegate.currentConfiguration!,
            )!;
        expect(dialogRouteInformation.uri, Uri(path: '/chat'));
        expect(dialogRouteInformation.state, {
          'workingRouter': {
            'hiddenPathSegments': ['dialog'],
          },
        });
        router.routeBack();
        await tester.pumpAndSettle();

        expect(find.text('chat'), findsOneWidget);
        expect(find.text('dialog'), findsNothing);
        expect(router.nullableData!.uri.path, '/chat');

        await router.routerDelegate.setNewRoutePath(
          await router.routeInformationParser!.parseRouteInformation(
            dialogRouteInformation,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('dialog'), findsOneWidget);
        expect(router.nullableData!.uri.path, '/chat');

        router.routeToStatic(Uri(path: '/chat/dialog'));
        await tester.pumpAndSettle();

        expect(find.text('dialog'), findsOneWidget);
        expect(router.nullableData!.uri.path, '/chat');
      },
    );

    testWidgets('children inherit hidden parent route visibility', (
      tester,
    ) async {
      late _BuilderLocation chat;
      late _BuilderLocation hiddenParent;
      late _BuilderLocation child;

      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _BuilderLocation(
            id: _Id.root,
            build: (builder, location) {
              builder.children = [
                chat = _BuilderLocation(
                  id: _Id.a,
                  build: (builder, location) {
                    builder.pathLiteral('chat');
                    builder.content = Content.widget(const Text('chat'));
                    builder.children = [
                      hiddenParent = _BuilderLocation(
                        id: _Id.b,
                        build: (builder, location) {
                          builder.pathVisibility = UriVisibility.hidden;
                          builder.pathLiteral('hidden');
                          builder.content = Content.widget(
                            const Text('hidden'),
                          );
                          builder.children = [
                            child = _BuilderLocation(
                              id: _Id.c,
                              build: (builder, location) {
                                builder.pathLiteral('child');
                                builder.content = Content.widget(
                                  const Text('child'),
                                );
                              },
                            ),
                          ];
                        },
                      ),
                    ];
                  },
                ),
              ];
            },
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
      );

      await _pumpRouterApp(tester, router);
      router.routeToStatic(Uri(path: '/chat'));
      await tester.pumpAndSettle();

      router.routeTo(
        ChildRouteTarget(
          start: chat,
          resolveChildPathNodes: () =>
              <RouteNode>[hiddenParent, child].toIList(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('child'), findsOneWidget);
      expect(router.nullableData!.uri.path, '/chat');
    });

    testWidgets('hidden query parameters stay in router state but not uri', (
      tester,
    ) async {
      late _BuilderLocation chat;
      late _BuilderLocation channel;
      late DefaultQueryParam<bool> search;

      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _BuilderLocation(
            id: _Id.root,
            build: (builder, location) {
              builder.children = [
                chat = _BuilderLocation(
                  id: _Id.a,
                  build: (builder, location) {
                    builder.pathLiteral('chat');
                    search = builder.defaultBoolQueryParam(
                      'search',
                      defaultValue: false,
                      visibility: UriVisibility.hidden,
                    );
                    builder.content = Content.widget(const Text('chat'));
                    builder.children = [
                      channel = _BuilderLocation(
                        id: _Id.b,
                        build: (builder, location) {
                          builder.pathLiteral('channel');
                          builder.content = Content.widget(
                            const Text('channel'),
                          );
                        },
                      ),
                    ];
                  },
                ),
              ];
            },
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
      );

      await _pumpRouterApp(tester, router);
      router.routeToStatic(
        Uri(path: '/chat/channel', queryParameters: {'search': 'true'}),
      );
      await tester.pumpAndSettle();

      expect(find.text('channel'), findsOneWidget);
      expect(router.nullableData!.param(search), true);
      expect(router.nullableData!.queryParameters.unlock, {'search': 'true'});
      expect(router.nullableData!.uri, Uri(path: '/chat/channel'));
      final searchRouteInformation = router.routeInformationParser!
          .restoreRouteInformation(
            router.routerDelegate.currentConfiguration!,
          )!;
      expect(searchRouteInformation.uri, Uri(path: '/chat/channel'));
      expect(searchRouteInformation.state, {
        'workingRouter': {
          'hiddenQueryParameters': {'search': 'true'},
        },
      });

      router.routeToStatic(Uri(path: '/chat/channel'));
      await tester.pumpAndSettle();

      expect(router.nullableData!.param(search), false);
      expect(router.nullableData!.uri, Uri(path: '/chat/channel'));

      await router.routerDelegate.setNewRoutePath(
        await router.routeInformationParser!.parseRouteInformation(
          searchRouteInformation,
        ),
      );
      await tester.pumpAndSettle();

      expect(router.nullableData!.param(search), true);
      expect(router.nullableData!.queryParameters.unlock, {'search': 'true'});
      expect(router.nullableData!.uri, Uri(path: '/chat/channel'));

      router.routeTo(
        ChildRouteTarget(
          start: chat,
          resolveChildPathNodes: () => <RouteNode>[channel].toIList(),
          writeQueryParameters: (nodes, query) {
            for (final node in nodes) {
              if (identical(node, chat)) {
                query(node, search, true);
              }
            }
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(router.nullableData!.param(search), true);
      expect(router.nullableData!.queryParameters.unlock, {'search': 'true'});
      expect(router.nullableData!.uri, Uri(path: '/chat/channel'));
    });

    testWidgets('node-scoped query parameters reset on child routes', (
      tester,
    ) async {
      late _BuilderLocation chat;
      late _BuilderLocation channel;
      late DefaultQueryParam<bool> search;

      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _BuilderLocation(
            id: _Id.root,
            build: (builder, location) {
              builder.children = [
                chat = _BuilderLocation(
                  id: _Id.a,
                  build: (builder, location) {
                    builder.pathLiteral('chat');
                    search = builder.defaultBoolQueryParam(
                      'search',
                      defaultValue: false,
                      scope: QueryParamScope.node,
                    );
                    builder.content = Content.builder(
                      (context, data) => Text('chat:${data.param(search)}'),
                    );
                    builder.children = [
                      channel = _BuilderLocation(
                        id: _Id.b,
                        build: (builder, location) {
                          builder.pathLiteral('channel');
                          builder.content = Content.widget(
                            const Text('channel'),
                          );
                        },
                      ),
                    ];
                  },
                ),
              ];
            },
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
      );

      await _pumpRouterApp(tester, router);
      router.routeToStatic(
        Uri(path: '/chat', queryParameters: {'search': 'true'}),
      );
      await tester.pumpAndSettle();

      expect(find.text('chat:true'), findsOneWidget);
      expect(router.nullableData!.param(search), true);
      expect(router.nullableData!.queryParameters.unlock, {'search': 'true'});
      expect(
        router.nullableData!.uri,
        Uri(path: '/chat', queryParameters: {'search': 'true'}),
      );

      router.routeTo(
        ChildRouteTarget(
          start: chat,
          resolveChildPathNodes: () => <RouteNode>[channel].toIList(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('channel'), findsOneWidget);
      expect(router.nullableData!.param(search), false);
      expect(router.nullableData!.queryParameters.unlock, isEmpty);
      expect(router.nullableData!.uri, Uri(path: '/chat/channel'));

      router.routeToStatic(
        Uri(path: '/chat/channel', queryParameters: {'search': 'true'}),
      );
      await tester.pumpAndSettle();

      expect(router.nullableData!.param(search), false);
      expect(router.nullableData!.queryParameters.unlock, isEmpty);
      expect(router.nullableData!.uri, Uri(path: '/chat/channel'));
    });

    testWidgets('unbound query parameters reset at the unbind route', (
      tester,
    ) async {
      late _BuilderLocation channel;
      late _BuilderLocation details;
      late DefaultQueryParam<bool> search;

      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _BuilderLocation(
            id: _Id.root,
            build: (builder, location) {
              builder.children = [
                _BuilderLocation(
                  id: _Id.a,
                  build: (builder, location) {
                    builder.pathLiteral('chat');
                    search = builder.defaultBoolQueryParam(
                      'search',
                      defaultValue: false,
                    );
                    builder.content = Content.widget(const Text('chat'));
                    builder.children = [
                      channel = _BuilderLocation(
                        id: _Id.b,
                        build: (builder, location) {
                          builder.pathLiteral('channel');
                          builder.content = Content.builder(
                            (context, data) =>
                                Text('channel:${data.param(search)}'),
                          );
                          builder.children = [
                            details = _BuilderLocation(
                              id: _Id.c,
                              build: (builder, location) {
                                builder.pathLiteral('details');
                                builder.unbindQueryParam(search);
                                builder.content = Content.widget(
                                  const Text('details'),
                                );
                              },
                            ),
                          ];
                        },
                      ),
                    ];
                  },
                ),
              ];
            },
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
      );

      await _pumpRouterApp(tester, router);
      router.routeToStatic(
        Uri(path: '/chat/channel', queryParameters: {'search': 'true'}),
      );
      await tester.pumpAndSettle();

      expect(find.text('channel:true'), findsOneWidget);
      expect(router.nullableData!.param(search), true);
      expect(router.nullableData!.queryParameters.unlock, {'search': 'true'});

      router.routeTo(
        ChildRouteTarget(
          start: channel,
          resolveChildPathNodes: () => <RouteNode>[details].toIList(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('details'), findsOneWidget);
      expect(router.nullableData!.param(search), false);
      expect(router.nullableData!.queryParameters.unlock, isEmpty);
      expect(router.nullableData!.uri, Uri(path: '/chat/channel/details'));

      router.routeToStatic(
        Uri(
          path: '/chat/channel/details',
          queryParameters: {'search': 'true'},
        ),
      );
      await tester.pumpAndSettle();

      expect(router.nullableData!.param(search), false);
      expect(router.nullableData!.queryParameters.unlock, isEmpty);
      expect(router.nullableData!.uri, Uri(path: '/chat/channel/details'));
    });

    testWidgets('hidden query state-only changes report browser navigation', (
      tester,
    ) async {
      late _BuilderLocation chat;
      late _BuilderLocation channel;
      late _BuilderOverlay searchOverlay;

      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _BuilderLocation(
            id: _Id.root,
            build: (builder, location) {
              builder.children = [
                chat = _BuilderLocation(
                  id: _Id.a,
                  build: (builder, location) {
                    builder.pathLiteral('chat');
                    final search = builder.defaultBoolQueryParam(
                      'search',
                      defaultValue: false,
                      visibility: UriVisibility.hidden,
                    );
                    builder.content = Content.widget(const Text('chat'));
                    builder.overlays = [
                      searchOverlay = _BuilderOverlay(
                        id: _overlaySearchId,
                        build: (builder, location) {
                          builder.conditions = [search.matches(true)];
                          builder.content = Content.widget(
                            const Text('search'),
                          );
                        },
                      ),
                    ];
                    builder.children = [
                      channel = _BuilderLocation(
                        id: _Id.b,
                        build: (builder, location) {
                          builder.pathLiteral('channel');
                          builder.content = Content.widget(
                            const Text('channel'),
                          );
                        },
                      ),
                    ];
                  },
                ),
              ];
            },
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
      );
      final informationProvider =
          router.routeInformationProvider! as WorkingRouteInformationProvider;

      await _pumpRouterApp(tester, router);
      router.routeToStatic(Uri(path: '/chat/channel'));
      await tester.pumpAndSettle();
      informationProvider.debugReportedTypes.clear();

      router.routeTo(
        OverlayRouteTarget(
          owner: chat,
          overlay: searchOverlay,
        ),
      );
      await tester.pumpAndSettle();

      expect(router.nullableData!.leaf, same(channel));
      expect(
        router.nullableData!.isMatched(
          (node) => node is _BuilderOverlay && identical(node, searchOverlay),
        ),
        isTrue,
      );
      expect(router.nullableData!.uri, Uri(path: '/chat/channel'));
      expect(router.nullableConfiguration!.hiddenQueryParameters.unlock, {
        'search': 'true',
      });
      expect(
        informationProvider.debugReportedTypes.last,
        RouteInformationReportingType.navigate,
      );
    });

    testWidgets(
      'routeTarget restores hidden path tail and hidden query state',
      (
        tester,
      ) async {
        late DefaultQueryParam<bool> search;

        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderLocation(
                    id: _Id.a,
                    build: (builder, location) {
                      builder.pathLiteral('chat');
                      search = builder.defaultBoolQueryParam(
                        'search',
                        defaultValue: false,
                        visibility: UriVisibility.hidden,
                      );
                      builder.content = Content.widget(const Text('chat'));
                      builder.children = [
                        _BuilderLocation(
                          id: _Id.b,
                          build: (builder, location) {
                            builder.pathVisibility = UriVisibility.hidden;
                            builder.pathLiteral('dialog');
                            builder.content = Content.widget(
                              const Text('dialog'),
                            );
                          },
                        ),
                      ];
                    },
                  ),
                  _BuilderLocation(
                    id: _Id.c,
                    build: (builder, location) {
                      builder.pathLiteral('other');
                      builder.content = Content.widget(const Text('other'));
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(
          Uri(path: '/chat/dialog', queryParameters: {'search': 'true'}),
        );
        await tester.pumpAndSettle();

        expect(find.text('dialog'), findsOneWidget);
        expect(router.nullableData!.uri, Uri(path: '/chat'));
        expect(router.nullableConfiguration!.hiddenPathSegments.unlock, [
          'dialog',
        ]);
        expect(router.nullableConfiguration!.hiddenQueryParameters.unlock, {
          'search': 'true',
        });

        router.revalidate();
        await tester.pumpAndSettle();

        expect(find.text('dialog'), findsOneWidget);
        expect(router.nullableData!.param(search), true);
        expect(router.nullableConfiguration!.hiddenPathSegments.unlock, [
          'dialog',
        ]);
        expect(router.nullableConfiguration!.hiddenQueryParameters.unlock, {
          'search': 'true',
        });
        final rememberedTarget = router.routeTarget;

        router.routeToStatic(Uri(path: '/other'));
        await tester.pumpAndSettle();
        router.routeTo(rememberedTarget);
        await tester.pumpAndSettle();

        expect(find.text('dialog'), findsOneWidget);
        expect(router.nullableData!.param(search), true);
        expect(router.nullableData!.uri, Uri(path: '/chat'));
        expect(router.nullableConfiguration!.hiddenPathSegments.unlock, [
          'dialog',
        ]);
        expect(router.nullableConfiguration!.hiddenQueryParameters.unlock, {
          'search': 'true',
        });
      },
    );

    testWidgets(
      'relativeUriAfter can be appended below a non-location route base',
      (tester) async {
        final accountShellId = RouteNodeId<Shell>();

        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  Shell(
                    id: accountShellId,
                    build: (builder, shell, routerKey) {
                      builder.pathLiteral('accounts');
                      builder.stringPathParam();
                      builder.children = [
                        _BuilderLocation(
                          id: _Id.a,
                          build: (builder, location) {
                            builder.pathLiteral('dashboard');
                            builder.defaultBoolQueryParam(
                              'search',
                              defaultValue: false,
                              visibility: UriVisibility.hidden,
                            );
                            builder.content = Content.widget(
                              const Text('dashboard'),
                            );
                            builder.children = [
                              _BuilderLocation(
                                id: _Id.b,
                                build: (builder, location) {
                                  builder.pathVisibility = UriVisibility.hidden;
                                  builder.pathLiteral('dialog');
                                  builder.content = Content.widget(
                                    const Text('dialog'),
                                  );
                                },
                              ),
                            ];
                          },
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(
          Uri.parse(
            '/accounts/missing/dashboard/dialog'
            '?search=true&accountScopedTargetUri=old',
          ),
        );
        await tester.pumpAndSettle();

        final relativeUri = router.nullableData!.relativeUriAfter(
          accountShellId,
        )!;
        expect(relativeUri.path, '/dashboard/dialog');
        expect(relativeUri.queryParameters, {
          'search': 'true',
          'accountScopedTargetUri': 'old',
        });

        final accountScopedTargetUri = relativeUri.replace(
          queryParameters: Map.of(relativeUri.queryParameters)
            ..remove('accountScopedTargetUri'),
        );
        router.routeTo(
          IdRouteBase(
            accountShellId,
            writePathParameters: (nodes, path) {
              for (final node in nodes) {
                if (node.id == accountShellId) {
                  final accountId =
                      node.pathParameters.single as PathParam<String>;
                  path(node, accountId, 'selected');
                }
              }
            },
          ).append(accountScopedTargetUri),
        );
        await tester.pumpAndSettle();

        expect(find.text('dialog'), findsOneWidget);
        expect(
          router.nullableData!.uri,
          Uri(path: '/accounts/selected/dashboard'),
        );
        expect(router.nullableConfiguration!.hiddenPathSegments.unlock, [
          'dialog',
        ]);
        expect(router.nullableConfiguration!.hiddenQueryParameters.unlock, {
          'search': 'true',
        });
        expect(
          router.nullableData!.queryParameters.containsKey(
            'accountScopedTargetUri',
          ),
          isFalse,
        );
      },
    );

    testWidgets(
      'location target scope keeps active child for matching target',
      (tester) async {
        final router = _buildParamRouter();

        IdRouteTarget itemTarget(String itemId) {
          return IdRouteTarget(
            _ParamId.item,
            writePathParameters: (nodes, path) {
              for (final node in nodes) {
                if (node is _ItemLocation) {
                  path(node, node.boundIdParameter, itemId);
                }
              }
            },
            writeQueryParameters: (nodes, query) {
              for (final node in nodes) {
                if (node is _ItemLocation) {
                  query(node, node.boundKeep, 'yes');
                }
              }
            },
          );
        }

        await _pumpRouterApp(tester, router);
        router.routeToStatic(
          Uri.parse('/item/123/details?keep=no&detail=open'),
        );
        await tester.pumpAndSettle();

        router.routeTo(itemTarget('123').scope);
        await tester.pumpAndSettle();

        expect(router.nullableData!.uri.path, '/item/123/details');
        expect(router.nullableData!.queryParameters.unlock, {
          'detail': 'open',
          'keep': 'yes',
        });

        router.routeTo(itemTarget('456').scope);
        await tester.pumpAndSettle();

        expect(router.nullableData!.uri, Uri.parse('/item/456?keep=yes'));
      },
    );

    testWidgets(
      'route base scope keeps active child or routes to fallback',
      (tester) async {
        final accountShellId = RouteNodeId<Shell>();
        late DefaultQueryParam<String> mode;

        IdRouteBase accountDashboardBase(String accountId) {
          return IdRouteBase(
            _Id.a,
            writePathParameters: (nodes, path) {
              for (final node in nodes) {
                if (node.id == accountShellId) {
                  final accountIdParam =
                      node.pathParameters.single as PathParam<String>;
                  path(node, accountIdParam, accountId);
                }
              }
            },
            writeQueryParameters: (nodes, query) {
              for (final node in nodes) {
                if (node.id == _Id.a) {
                  query(node, mode, mode.defaultValue);
                }
              }
            },
          );
        }

        final router = WorkingRouter(
          buildRouteNodes: (_) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  Shell(
                    id: accountShellId,
                    build: (builder, shell, routerKey) {
                      builder.pathLiteral('accounts');
                      builder.stringPathParam();
                      builder.children = [
                        _BuilderLocation(
                          id: _Id.a,
                          build: (builder, location) {
                            builder.pathLiteral('dashboard');
                            mode = builder.defaultStringQueryParam(
                              'mode',
                              defaultValue: 'absent',
                            );
                            builder.content = Content.widget(
                              const Text('dashboard'),
                            );
                            builder.children = [
                              _BuilderLocation(
                                id: _Id.b,
                                build: (builder, location) {
                                  builder.pathLiteral('details');
                                  builder.content = Content.widget(
                                    const Text('details'),
                                  );
                                },
                              ),
                            ];
                          },
                        ),
                      ];
                    },
                  ),
                  _BuilderLocation(
                    id: _Id.c,
                    build: (builder, location) {
                      builder.pathLiteral('settings');
                      builder.content = Content.widget(const Text('settings'));
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(
          Uri.parse('/accounts/123/dashboard/details?mode=present'),
        );
        await tester.pumpAndSettle();

        router.routeTo(
          accountDashboardBase('123').scope(
            fallback: accountDashboardBase('123').append(Uri()),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          router.nullableData!.uri,
          Uri.parse('/accounts/123/dashboard/details'),
        );
        expect(router.nullableData!.queryParameters.containsKey('mode'), false);

        router.routeToStatic(Uri(path: '/settings'));
        await tester.pumpAndSettle();

        router.routeTo(
          accountDashboardBase('123').scope(
            fallback: accountDashboardBase('123').append(Uri()),
          ),
        );
        await tester.pumpAndSettle();

        expect(router.nullableData!.uri, Uri.parse('/accounts/123/dashboard'));
      },
    );

    testWidgets(
      'constrainToNavigator trims to deepest route still rendered inside target navigator',
      (tester) async {
        var desktop = true;
        late DefaultQueryParam<String> filter;

        final router = WorkingRouter(
          buildRouteNodes: (rootRouterKey) => [
            _BuilderLocation(
              id: _Id.root,
              build: (builder, location) {
                builder.children = [
                  _BuilderMultiShellLocation(
                    id: _Id.chat,
                    navigatorEnabled: desktop,
                    build: (builder, location, contentSlot) {
                      builder.pathLiteral('chat');
                      filter = builder.defaultStringQueryParam(
                        'filter',
                        defaultValue: 'all',
                      );
                      builder.shellContent = MultiShellContent.builder((
                        context,
                        data,
                        slots,
                      ) {
                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              height: 80,
                              child: slots.child(contentSlot),
                            ),
                          ],
                        );
                      });
                      builder.content = Content.widget(
                        const Text('chat-root'),
                      );
                      builder.children = [
                        _ChannelLocation(
                          parentRouterKey: desktop
                              ? contentSlot.routerKey
                              : rootRouterKey,
                        ),
                      ];
                    },
                  ),
                ];
              },
            ),
          ],
          noContentWidget: const SizedBox.shrink(),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri.parse('/chat/channel/42?filter=unread'));
        await tester.pumpAndSettle();

        expect(find.text('channel:42'), findsOneWidget);
        final rememberedTarget = router.routeTarget;

        desktop = false;
        router.refresh();
        await tester.pumpAndSettle();

        router.routeTo(
          rememberedTarget.constrainToNavigator(
            locationId: _Id.chat,
            fallback: StaticRouteTarget(Uri(path: '/chat')),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('chat-root'), findsOneWidget);
        expect(find.text('channel:42'), findsNothing);
        expect(router.nullableData!.uri, Uri.parse('/chat?filter=unread'));
        expect(router.nullableData!.param(filter), 'unread');
      },
    );

    testWidgets('query parameters inherit hidden visibility by key', (
      tester,
    ) async {
      late DefaultQueryParam<String> tab;

      final router = WorkingRouter(
        buildRouteNodes: (_) => [
          _BuilderLocation(
            id: _Id.root,
            build: (builder, location) {
              builder.children = [
                _BuilderLocation(
                  id: _Id.a,
                  build: (builder, location) {
                    builder.pathLiteral('chat');
                    builder.defaultStringQueryParam(
                      'tab',
                      defaultValue: 'list',
                      visibility: UriVisibility.hidden,
                    );
                    builder.content = Content.widget(const Text('chat'));
                    builder.children = [
                      _BuilderLocation(
                        id: _Id.b,
                        build: (builder, location) {
                          builder.pathLiteral('channel');
                          tab = builder.defaultStringQueryParam(
                            'tab',
                            defaultValue: 'list',
                          );
                          builder.content = Content.widget(
                            const Text('channel'),
                          );
                        },
                      ),
                    ];
                  },
                ),
              ];
            },
          ),
        ],
        noContentWidget: const SizedBox.shrink(),
      );

      await _pumpRouterApp(tester, router);
      router.routeToStatic(
        Uri(path: '/chat/channel', queryParameters: {'tab': 'details'}),
      );
      await tester.pumpAndSettle();

      expect(router.nullableData!.param(tab), 'details');
      expect(router.nullableData!.queryParameters.unlock, {'tab': 'details'});
      expect(router.nullableData!.uri, Uri(path: '/chat/channel'));
    });
  });

  group('refresh', () {
    testWidgets(
      'throws AssertionError when called while the resolver runs',
      (tester) => _expectNavigationFromResolverFails(
        tester,
        from: Uri(path: '/a/b'),
        navigate: (router) => router.refresh(),
      ),
    );

    testWidgets(
      'throws AssertionError when called while the resolver resolves the '
      'first route',
      (tester) => _expectNavigationFromResolverFails(
        tester,
        from: null,
        navigate: (router) => router.refresh(),
      ),
    );

    testWidgets(
      'replaces the history entry when the resolver redirects the refreshed '
      'route',
      (tester) => _expectRevalidationRedirectReplacesHistoryEntry(
        tester,
        revalidate: (router) => router.refresh(),
      ),
    );

    testWidgets(
      'commits the rebuilt tree and runs afterLeave without asking canLeave '
      'when the current location is removed',
      (tester) async {
        var includeB = true;
        var canLeaveCalls = 0;
        final afterLeaveTransitions = <RouteTransition>[];
        final router = _buildRefreshRouter(
          buildChildrenOfA: () => [
            if (includeB)
              _guardedRefreshLocation(
                canLeave: () async {
                  canLeaveCalls += 1;
                  return false;
                },
                afterLeave: afterLeaveTransitions.add,
              )
            else
              _PathLocation(
                id: _PathId.c,
                path: 'b',
                child: const Text('replacement'),
              ),
          ],
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();

        includeB = false;
        router.refresh();
        await tester.pumpAndSettle();

        expect(router.nullableData?.uri.path, '/a/b');
        expect(router.nullableData?.leaf?.id, _PathId.c);
        expect(find.text('replacement'), findsOneWidget);
        expect(canLeaveCalls, 0);
        expect(afterLeaveTransitions, hasLength(1));
        expect(afterLeaveTransitions.single.to.leaf?.id, _PathId.c);
        expect(
          afterLeaveTransitions.single.policy,
          RouteTransitionPolicy.mandatory,
        );
      },
    );

    testWidgets(
      'commits a standard resolver redirect into the rebuilt tree without '
      'asking canLeave',
      (tester) async {
        var includeB = true;
        var canLeaveCalls = 0;
        var afterLeaveCalls = 0;
        final refreshTransitions = <TransitionRequest>[];
        final completed = <RouteTransition>[];
        final router = _buildRefreshRouter(
          buildChildrenOfA: () => [
            if (includeB)
              _guardedRefreshLocation(
                canLeave: () async {
                  canLeaveCalls += 1;
                  return false;
                },
                afterLeave: (_) {
                  afterLeaveCalls += 1;
                },
              )
            else
              _PathLocation(
                id: _PathId.c,
                path: 'c',
                child: const Text('c'),
              ),
          ],
          onTransitionCompleted: (_, transition) => completed.add(transition),
          resolveTransition: (_, transition) {
            if (transition.trigger == RouteTransitionTrigger.revalidation ||
                transition.trigger == RouteTransitionTrigger.redirect) {
              refreshTransitions.add(transition);
            }
            if (transition.trigger == RouteTransitionTrigger.revalidation &&
                transition.to.routeNodes.isEmpty) {
              // `/a/c` only exists in the rebuilt tree.
              return RedirectTransition.toUri(
                Uri(path: '/a/c'),
                cause: 'removed',
              );
            }
            return const AllowTransition();
          },
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();
        completed.clear();

        includeB = false;
        router.refresh();
        await tester.pumpAndSettle();

        expect(router.nullableData?.uri.path, '/a/c');
        expect(completed, hasLength(1));
        expect(completed.single.trigger, RouteTransitionTrigger.revalidation);
        expect(completed.single.policy, RouteTransitionPolicy.mandatory);
        expect(completed.single.redirects.single.cause, 'removed');
        expect(router.nullableData?.leaf?.id, _PathId.c);
        expect(find.text('c'), findsOneWidget);
        expect(canLeaveCalls, 0);
        expect(afterLeaveCalls, 1);
        expect(
          refreshTransitions.map((it) => (it.trigger, it.policy)),
          [
            (
              RouteTransitionTrigger.revalidation,
              RouteTransitionPolicy.mandatory,
            ),
            (RouteTransitionTrigger.redirect, RouteTransitionPolicy.mandatory),
          ],
        );
      },
    );

    testWidgets(
      'throws StateError and keeps the committed tree when the resolver '
      'blocks',
      (tester) async {
        var includeB = true;
        final router = _buildRefreshRouter(
          buildChildrenOfA: () => [
            if (includeB) _PathLocation(id: _PathId.b, path: 'b'),
          ],
          resolveTransition: (_, transition) {
            if (transition.trigger == RouteTransitionTrigger.revalidation) {
              return const BlockTransition();
            }
            return const AllowTransition();
          },
        );

        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pump();
        final committedLeaf = router.nullableData?.leaf;
        expect(committedLeaf, isNotNull);

        includeB = false;
        expect(
          router.refresh,
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              contains('was blocked by the route transition resolver'),
            ),
          ),
        );
        await tester.pump();

        expect(identical(router.nullableData?.leaf, committedLeaf), isTrue);
        expect(router.nullableData?.uri.path, '/a/b');

        router.routeToId(_PathId.b);
        await tester.pump();
        expect(router.nullableData?.uri.path, '/a/b');
      },
    );

    testWidgets(
      'keeps the current location without leave callbacks when it survives '
      'the rebuild',
      (tester) async {
        var includeC = false;
        var canLeaveCalls = 0;
        var afterLeaveCalls = 0;
        final refreshTransitions = <TransitionRequest>[];
        final router = _buildRefreshRouter(
          buildChildrenOfA: () => [
            _guardedRefreshLocation(
              canLeave: () async {
                canLeaveCalls += 1;
                return false;
              },
              afterLeave: (_) {
                afterLeaveCalls += 1;
              },
            ),
            if (includeC) _PathLocation(id: _PathId.c, path: 'c'),
          ],
          resolveTransition: (_, transition) {
            if (transition.trigger == RouteTransitionTrigger.revalidation) {
              refreshTransitions.add(transition);
            }
            return const AllowTransition();
          },
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();
        final committedLeaf = router.nullableData?.leaf;

        includeC = true;
        router.refresh();
        await tester.pumpAndSettle();

        expect(router.nullableData?.uri.path, '/a/b');
        expect(identical(router.nullableData?.leaf, committedLeaf), isFalse);
        expect(find.text('b'), findsOneWidget);
        expect(canLeaveCalls, 0);
        expect(afterLeaveCalls, 0);
        expect(
          refreshTransitions.single.policy,
          RouteTransitionPolicy.mandatory,
        );

        router.routeToStatic(Uri(path: '/a/c'));
        await tester.pump();
        expect(canLeaveCalls, 1);
        expect(router.nullableData?.uri.path, '/a/b');
      },
    );
  });

  group('revalidate', () {
    testWidgets(
      'replaces the history entry when the resolver redirects the '
      'revalidated route',
      (tester) => _expectRevalidationRedirectReplacesHistoryEntry(
        tester,
        revalidate: (router) => router.revalidate(),
      ),
    );

    testWidgets(
      'keeps the current route when canLeave declines a standard '
      'revalidation redirect',
      (tester) async {
        var routeIsInvalid = false;
        var canLeaveCalls = 0;
        var afterLeaveCalls = 0;
        final router = _buildRouter(
          resolveTransition: (_, transition) {
            if (routeIsInvalid &&
                transition.trigger == RouteTransitionTrigger.revalidation) {
              return RedirectTransition.toUri(Uri(path: '/c'));
            }
            return const AllowTransition();
          },
          canLeave: () async {
            canLeaveCalls += 1;
            return false;
          },
          afterLeave: (_) {
            afterLeaveCalls += 1;
          },
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();

        routeIsInvalid = true;
        router.revalidate();
        await tester.pumpAndSettle();

        expect(router.nullableData?.uri.path, '/a/b');
        expect(canLeaveCalls, 1);
        expect(afterLeaveCalls, 0);
      },
    );

    testWidgets(
      'commits the resolving navigation and then revalidates its route when '
      'called while the resolver runs',
      (tester) async {
        var notifyDuringResolve = false;
        final requests = <TransitionRequest>[];
        final completed = <RouteTransition>[];
        late final WorkingRouter router;
        router = _buildRouter(
          resolveTransition: (_, request) {
            requests.add(request);
            if (notifyDuringResolve) {
              notifyDuringResolve = false;
              router.revalidate();
            }
            return const AllowTransition();
          },
          onTransitionCompleted: (_, transition) => completed.add(transition),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a'));
        await tester.pumpAndSettle();
        requests.clear();
        completed.clear();

        notifyDuringResolve = true;
        router.routeToStatic(Uri(path: '/c'));
        await tester.pumpAndSettle();

        expect(router.nullableData?.uri.path, '/c');
        expect(requests.map((it) => (it.trigger, it.from?.uri, it.to.uri)), [
          (
            RouteTransitionTrigger.programmatic,
            Uri(path: '/a'),
            Uri(path: '/c'),
          ),
          (
            RouteTransitionTrigger.revalidation,
            Uri(path: '/c'),
            Uri(path: '/c'),
          ),
        ]);
        expect(completed.map((it) => (it.trigger, it.changed)), [
          (RouteTransitionTrigger.programmatic, true),
          (RouteTransitionTrigger.revalidation, false),
        ]);
      },
    );

    testWidgets(
      'commits the first navigation when called while the resolver resolves '
      'it',
      (tester) async {
        var notifyDuringResolve = true;
        late final WorkingRouter router;
        router = _buildRouter(
          resolveTransition: (_, _) {
            if (notifyDuringResolve) {
              notifyDuringResolve = false;
              router.revalidate();
            }
            return const AllowTransition();
          },
        );

        router.routeToStatic(Uri(path: '/c'));
        await tester.pump();

        expect(router.nullableData?.uri.path, '/c');
      },
    );

    testWidgets(
      'revalidates the current route when called while the resolver blocks '
      'a navigation',
      (tester) async {
        var routeIsInvalid = false;
        late final WorkingRouter router;
        router = _buildRouter(
          resolveTransition: (_, request) {
            if (request.to.uri.path == '/c') {
              // Reading the changed state notifies its listener.
              routeIsInvalid = true;
              router.revalidate();
              return const BlockTransition();
            }
            if (routeIsInvalid &&
                request.trigger == RouteTransitionTrigger.revalidation) {
              return RedirectTransition.toUri(Uri(path: '/'));
            }
            return const AllowTransition();
          },
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a'));
        await tester.pumpAndSettle();

        router.routeToStatic(Uri(path: '/c'));
        await tester.pumpAndSettle();

        expect(router.nullableData?.uri.path, '/');
      },
    );

    testWidgets(
      'redirects away from the current route without waiting for canLeave '
      'for a mandatory redirect when called while the resolver resolves a '
      'navigation that waits for it',
      (tester) async {
        final leave = Completer<bool>();
        var routeIsInvalid = false;
        var canLeaveCalls = 0;
        var afterLeaveCalls = 0;
        final completed = <RouteTransition>[];
        late final WorkingRouter router;
        router = _buildRouter(
          resolveTransition: (_, request) {
            if (request.trigger == RouteTransitionTrigger.revalidation &&
                routeIsInvalid) {
              return RedirectTransition.toUri(
                Uri(path: '/'),
                policy: .mandatory,
              );
            }
            if (request.to.uri.path == '/c' && !routeIsInvalid) {
              // Reading the changed state notifies its listener.
              routeIsInvalid = true;
              router.revalidate();
            }
            return const AllowTransition();
          },
          canLeave: () {
            canLeaveCalls += 1;
            return leave.future;
          },
          afterLeave: (_) {
            afterLeaveCalls += 1;
          },
          onTransitionCompleted: (_, transition) => completed.add(transition),
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();
        completed.clear();

        router.routeToStatic(Uri(path: '/c'));
        await tester.pump();

        expect(router.nullableData?.uri.path, '/');
        expect(canLeaveCalls, 1);
        expect(afterLeaveCalls, 1);

        leave.complete(true);
        await tester.pumpAndSettle();

        expect(router.nullableData?.uri.path, '/');
        expect(afterLeaveCalls, 1);
        expect(completed.map((it) => (it.trigger, it.to.uri.path)), [
          (RouteTransitionTrigger.revalidation, '/'),
        ]);
      },
    );

    testWidgets(
      'asks canLeave again for a standard redirect of the current route when '
      'called while the resolver resolves a navigation that waits for it',
      (tester) async {
        final leaves = <Completer<bool>>[];
        var routeIsInvalid = false;
        late final WorkingRouter router;
        router = _buildRouter(
          resolveTransition: (_, request) {
            if (request.trigger == RouteTransitionTrigger.revalidation &&
                routeIsInvalid) {
              return RedirectTransition.toUri(Uri(path: '/'));
            }
            if (request.to.uri.path == '/c' && !routeIsInvalid) {
              // Reading the changed state notifies its listener.
              routeIsInvalid = true;
              router.revalidate();
            }
            return const AllowTransition();
          },
          canLeave: () {
            final leave = Completer<bool>();
            leaves.add(leave);
            return leave.future;
          },
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();

        router.routeToStatic(Uri(path: '/c'));
        await tester.pump();

        expect(leaves, hasLength(2));
        expect(router.nullableData?.uri.path, '/a/b');

        leaves.first.complete(true);
        await tester.pumpAndSettle();
        expect(router.nullableData?.uri.path, '/a/b');

        leaves.last.complete(true);
        await tester.pumpAndSettle();
        expect(router.nullableData?.uri.path, '/');
      },
    );

    for (final allowLeave in [true, false]) {
      testWidgets(
        'keeps a navigation waiting for canLeave, which then '
        '${allowLeave ? 'allows' : 'declines'} it, when called while the '
        'resolver resolves it and the current route stays valid',
        (tester) async {
          final leave = Completer<bool>();
          var notifyDuringResolve = false;
          final completed = <RouteTransition>[];
          late final WorkingRouter router;
          router = _buildRouter(
            resolveTransition: (_, _) {
              if (notifyDuringResolve) {
                notifyDuringResolve = false;
                router.revalidate();
              }
              return const AllowTransition();
            },
            canLeave: () => leave.future,
            onTransitionCompleted: (_, transition) => completed.add(transition),
          );

          await _pumpRouterApp(tester, router);
          router.routeToStatic(Uri(path: '/a/b'));
          await tester.pumpAndSettle();
          completed.clear();

          notifyDuringResolve = true;
          router.routeToStatic(Uri(path: '/c'));
          await tester.pump();

          expect(
            completed.map((it) => (it.trigger, it.to.uri.path, it.changed)),
            [(RouteTransitionTrigger.revalidation, '/a/b', false)],
          );

          leave.complete(allowLeave);
          await tester.pumpAndSettle();

          expect(router.nullableData?.uri.path, allowLeave ? '/c' : '/a/b');
        },
      );
    }

    testWidgets(
      'does not recheck the destination of a navigation waiting for canLeave '
      'after it commits when called while the resolver resolves it',
      (tester) async {
        final leave = Completer<bool>();
        var notifyDuringResolve = false;
        var destinationIsForbidden = false;
        late final WorkingRouter router;
        router = _buildRouter(
          resolveTransition: (_, request) {
            if (notifyDuringResolve) {
              notifyDuringResolve = false;
              router.revalidate();
            }
            if (destinationIsForbidden && request.to.uri.path == '/c') {
              return RedirectTransition.toUri(
                Uri(path: '/'),
                policy: .mandatory,
              );
            }
            return const AllowTransition();
          },
          canLeave: () => leave.future,
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();

        notifyDuringResolve = true;
        router.routeToStatic(Uri(path: '/c'));
        await tester.pump();

        // State forbids the destination while canLeave waits. A revalidation
        // then checks only the current route.
        destinationIsForbidden = true;
        router.revalidate();
        leave.complete(true);
        await tester.pumpAndSettle();

        expect(router.nullableData?.uri.path, '/c');
      },
    );

    testWidgets(
      'keeps a navigation waiting for canLeave when called while the resolver '
      'resolves it and the resolver blocks the revalidation',
      (tester) async {
        final leave = Completer<bool>();
        var notifyDuringResolve = false;
        final revalidations = <TransitionRequest>[];
        late final WorkingRouter router;
        router = _buildRouter(
          resolveTransition: (_, request) {
            if (request.trigger == RouteTransitionTrigger.revalidation) {
              revalidations.add(request);
              return const BlockTransition();
            }
            if (notifyDuringResolve) {
              notifyDuringResolve = false;
              router.revalidate();
            }
            return const AllowTransition();
          },
          canLeave: () => leave.future,
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();

        notifyDuringResolve = true;
        router.routeToStatic(Uri(path: '/c'));
        await tester.pump();

        expect(revalidations.single.to.uri.path, '/a/b');

        leave.complete(true);
        await tester.pumpAndSettle();

        expect(router.nullableData?.uri.path, '/c');
      },
    );

    testWidgets(
      'revalidates the current route when called while the resolver resolves '
      'an unchanged navigation',
      (tester) async {
        var notifyDuringResolve = false;
        final requests = <TransitionRequest>[];
        late final WorkingRouter router;
        router = _buildRouter(
          resolveTransition: (_, request) {
            requests.add(request);
            if (notifyDuringResolve) {
              notifyDuringResolve = false;
              router.revalidate();
            }
            return const AllowTransition();
          },
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a'));
        await tester.pumpAndSettle();
        requests.clear();

        notifyDuringResolve = true;
        router.routeToStatic(Uri(path: '/a'));
        await tester.pumpAndSettle();

        expect(requests.map((it) => (it.trigger, it.to.uri.path)), [
          (RouteTransitionTrigger.programmatic, '/a'),
          (RouteTransitionTrigger.revalidation, '/a'),
        ]);
      },
    );

    testWidgets(
      'revalidates the current route when called while the resolver resolves '
      'a navigation that throws',
      (tester) async {
        final standardRevalidations = <TransitionRequest>[];
        late final WorkingRouter router;
        router = _buildRouter(
          resolveTransition: (_, request) {
            if (request.trigger != RouteTransitionTrigger.revalidation) {
              return const AllowTransition();
            }
            if (request.policy == RouteTransitionPolicy.mandatory) {
              // A refresh; blocking it throws a StateError.
              router.revalidate();
              return const BlockTransition();
            }
            standardRevalidations.add(request);
            return const AllowTransition();
          },
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a'));
        await tester.pumpAndSettle();

        expect(router.refresh, throwsStateError);
        await tester.pumpAndSettle();

        expect(standardRevalidations.single.to.uri.path, '/a');
      },
    );

    testWidgets(
      'is superseded by a navigation that the resolver starts without '
      'assertions while it revalidates',
      (tester) async {
        var navigateFromResolver = false;
        late final WorkingRouter router;
        router = _buildRouter(
          resolveTransition: (_, request) {
            if (navigateFromResolver &&
                request.trigger == RouteTransitionTrigger.revalidation) {
              navigateFromResolver = false;
              router.routeToStatic(Uri(path: '/a'));
              return RedirectTransition.toUri(
                Uri(path: '/c'),
                policy: .mandatory,
              );
            }
            return const AllowTransition();
          },
        )..debugAssertNoNavigationWhileResolving = false;

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();

        navigateFromResolver = true;
        router.revalidate();
        await tester.pumpAndSettle();

        expect(router.nullableData?.uri.path, '/a');
      },
    );

    testWidgets(
      'revalidates once when called several times while the resolver runs',
      (tester) async {
        var notifyDuringResolve = false;
        final revalidations = <TransitionRequest>[];
        late final WorkingRouter router;
        router = _buildRouter(
          resolveTransition: (_, request) {
            if (request.trigger == RouteTransitionTrigger.revalidation) {
              revalidations.add(request);
            }
            if (notifyDuringResolve) {
              notifyDuringResolve = false;
              router.revalidate();
              router.revalidate();
            }
            return const AllowTransition();
          },
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a'));
        await tester.pumpAndSettle();

        notifyDuringResolve = true;
        router.routeToStatic(Uri(path: '/c'));
        await tester.pumpAndSettle();

        expect(router.nullableData?.uri.path, '/c');
        expect(revalidations.single.to.uri.path, '/c');
      },
    );

    testWidgets(
      'keeps a navigation waiting for canLeave when the current route stays '
      'valid',
      (tester) async {
        final leave = Completer<bool>();
        final router = _buildRouter(canLeave: () => leave.future);

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();

        router.routeToStatic(Uri(path: '/a'));
        await tester.pump();
        router.revalidate();
        leave.complete(true);
        await tester.pumpAndSettle();

        expect(router.nullableData?.uri.path, '/a');
      },
    );

    testWidgets(
      'keeps a navigation waiting for canLeave when the resolver blocks the '
      'revalidation',
      (tester) async {
        final leave = Completer<bool>();
        final router = _buildRouter(
          resolveTransition: (_, request) {
            if (request.trigger == RouteTransitionTrigger.revalidation) {
              return const BlockTransition();
            }
            return const AllowTransition();
          },
          canLeave: () => leave.future,
        );

        await _pumpRouterApp(tester, router);
        router.routeToStatic(Uri(path: '/a/b'));
        await tester.pumpAndSettle();

        router.routeToStatic(Uri(path: '/a'));
        await tester.pump();
        router.revalidate();
        leave.complete(true);
        await tester.pumpAndSettle();

        expect(router.nullableData?.uri.path, '/a');
      },
    );

    testWidgets(
      'does not call the resolver before the router has a current route',
      (tester) async {
        var resolverCalls = 0;
        final router = _buildRouter(
          resolveTransition: (_, _) {
            resolverCalls += 1;
            return const AllowTransition();
          },
        );

        router.revalidate();
        await tester.pump();

        expect(resolverCalls, 0);
        expect(router.nullableData, isNull);
      },
    );
  });

  group('routeBack', () {
    testWidgets(
      'throws AssertionError when called while the resolver runs',
      (tester) => _expectNavigationFromResolverFails(
        tester,
        from: Uri(path: '/a/b'),
        navigate: (router) => router.routeBack(),
      ),
    );

    testWidgets(
      'throws AssertionError when called while the resolver runs and there '
      'is nothing to route back to',
      (tester) => _expectNavigationFromResolverFails(
        tester,
        from: Uri(path: '/'),
        navigate: (router) => router.routeBack(),
      ),
    );
  });

  group('routeBackInNavigator', () {
    testWidgets(
      'throws AssertionError when called while the resolver runs',
      (tester) => _expectNavigationFromResolverFails(
        tester,
        from: Uri(path: '/a/b'),
        navigate: (router) => router.routeBackInNavigator(router.rootRouterKey),
      ),
    );

    testWidgets(
      'throws AssertionError when called while the resolver resolves the '
      'first route',
      (tester) => _expectNavigationFromResolverFails(
        tester,
        from: null,
        navigate: (router) => router.routeBackInNavigator(router.rootRouterKey),
      ),
    );
  });
}

/// Expects that [navigate] fails an assertion when the resolver calls it
/// while it resolves a navigation from [from] to `/c`, and that the router
/// stays usable afterwards.
///
/// When [from] is null, the router has no current route yet.
Future<void> _expectNavigationFromResolverFails(
  WidgetTester tester, {
  required Uri? from,
  required void Function(WorkingRouter router) navigate,
}) async {
  var navigateFromResolver = false;
  late final WorkingRouter router;
  router = _buildRouter(
    resolveTransition: (_, request) {
      if (navigateFromResolver && request.to.uri.path == '/c') {
        navigate(router);
      }
      return const AllowTransition();
    },
  );

  if (from != null) {
    await _pumpRouterApp(tester, router);
    router.routeToStatic(from);
    await tester.pumpAndSettle();
  }

  navigateFromResolver = true;
  expect(
    () => router.routeToStatic(Uri(path: '/c')),
    throwsA(
      isA<AssertionError>().having(
        (error) => error.message,
        'message',
        contains('was called while the transition resolver was running'),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(router.nullableData?.uri, from);

  navigateFromResolver = false;
  router.routeToStatic(Uri(path: '/c'));
  await tester.pumpAndSettle();
  expect(router.nullableData?.uri.path, '/c');
}

TransitionDecision _redirectAToC(WorkingRouter _, TransitionRequest request) {
  if (request.to.uri.path == '/a') {
    return RedirectTransition.toUri(Uri(path: '/c'));
  }
  return const AllowTransition();
}

WorkingRouteInformationProvider _informationProviderOf(WorkingRouter router) {
  return router.routeInformationProvider! as WorkingRouteInformationProvider;
}

/// Revalidates `/a/b` with [revalidate] after it became invalid, so that the
/// resolver redirects it to `/c`, and expects that the redirect replaces the
/// browser history entry of `/a/b`.
Future<void> _expectRevalidationRedirectReplacesHistoryEntry(
  WidgetTester tester, {
  required void Function(WorkingRouter router) revalidate,
}) async {
  var routeIsInvalid = false;
  final router = _buildRouter(
    resolveTransition: (_, request) {
      if (routeIsInvalid &&
          request.trigger == RouteTransitionTrigger.revalidation) {
        return RedirectTransition.toUri(Uri(path: '/c'), policy: .mandatory);
      }
      return const AllowTransition();
    },
  );
  final informationProvider = _informationProviderOf(router);

  await _pumpRouterApp(tester, router);
  router.routeToStatic(Uri(path: '/a/b'));
  await tester.pumpAndSettle();
  informationProvider.debugReportedTypes.clear();

  routeIsInvalid = true;
  revalidate(router);
  await tester.pumpAndSettle();

  expect(router.nullableData?.uri.path, '/c');
  expect(
    informationProvider.debugReportedTypes.last,
    RouteInformationReportingType.neglect,
  );
}

Future<void> _pumpApp(WidgetTester tester, WorkingRouter router) async {
  await _pumpRouterApp(tester, router);
}

Future<void> _pumpRouterApp(
  WidgetTester tester,
  WorkingRouter router,
) async {
  await tester.pumpWidget(MaterialApp.router(routerConfig: router));
  await tester.pump();
}

WorkingRouter _buildRouter({
  TransitionResolver? resolveTransition,
  Future<bool> Function()? canLeave,
  FutureOr<void> Function(RouteTransition transition)? afterLeave,
  TransitionCompletedCallback? onTransitionCompleted,
  int redirectLimit = 5,
  Widget noContentWidget = const SizedBox.shrink(),
}) {
  return WorkingRouter(
    buildRouteNodes: (_) => [
      _PathLocation(
        id: _PathId.root,
        path: '',
        child: const Text('root'),
        children: [
          _PathLocation(
            id: _PathId.a,
            path: 'a',
            child: const Text('a'),
            children: [
              _PathLocation(
                id: _PathId.b,
                path: 'b',
                child: LocationObserver(
                  canLeave: canLeave,
                  afterLeave: afterLeave,
                  child: const Text('b'),
                ),
                children: [],
              ),
            ],
          ),
          _PathLocation(
            id: _PathId.c,
            path: 'c',
            child: const Text('c'),
            children: [],
          ),
        ],
      ),
    ],
    noContentWidget: noContentWidget,
    resolveTransition: resolveTransition,
    onTransitionCompleted: onTransitionCompleted,
    redirectLimit: redirectLimit,
  );
}

/// Builds `/a` whose children are rebuilt on every [WorkingRouter.refresh].
WorkingRouter _buildRefreshRouter({
  required List<RouteNode> Function() buildChildrenOfA,
  TransitionResolver? resolveTransition,
  TransitionCompletedCallback? onTransitionCompleted,
}) {
  return WorkingRouter(
    buildRouteNodes: (_) => [
      _PathLocation(
        id: _PathId.root,
        path: '',
        children: [
          _PathLocation(
            id: _PathId.a,
            path: 'a',
            children: buildChildrenOfA(),
          ),
        ],
      ),
    ],
    noContentWidget: const SizedBox.shrink(),
    resolveTransition: resolveTransition,
    onTransitionCompleted: onTransitionCompleted,
  );
}

_PathLocation _guardedRefreshLocation({
  required Future<bool> Function() canLeave,
  required FutureOr<void> Function(RouteTransition transition) afterLeave,
}) {
  return _PathLocation(
    id: _PathId.b,
    path: 'b',
    child: LocationObserver(
      canLeave: canLeave,
      afterLeave: afterLeave,
      child: const Text('b'),
    ),
  );
}

WorkingRouter _buildOrderRouter({
  Future<bool> Function()? canLeaveA,
  Future<bool> Function()? canLeaveB,
  FutureOr<void> Function(RouteTransition transition)? afterLeaveA,
  FutureOr<void> Function(RouteTransition transition)? afterLeaveB,
}) {
  return WorkingRouter(
    buildRouteNodes: (_) => [
      _PathLocation(
        id: _PathId.root,
        path: '',
        child: const Text('root'),
        children: [
          _PathLocation(
            id: _PathId.a,
            path: 'a',
            child: LocationObserver(
              canLeave: canLeaveA,
              afterLeave: afterLeaveA,
              child: const Text('a'),
            ),
            children: [
              _PathLocation(
                id: _PathId.b,
                path: 'b',
                child: LocationObserver(
                  canLeave: canLeaveB,
                  afterLeave: afterLeaveB,
                  child: const Text('b'),
                ),
                children: [],
              ),
            ],
          ),
          _PathLocation(
            id: _PathId.c,
            path: 'c',
            child: const Text('c'),
            children: [],
          ),
        ],
      ),
    ],
    noContentWidget: const SizedBox.shrink(),
  );
}

WorkingRouter _buildParamRouter() {
  return WorkingRouter(
    buildRouteNodes: (_) => [
      _ParamRootLocation(
        id: _ParamId.root,
        children: [
          _ItemLocation(
            id: _ParamId.item,
            children: [
              _DetailLocation(id: _ParamId.details, path: 'details'),
            ],
          ),
        ],
      ),
    ],
    noContentWidget: const SizedBox.shrink(),
  );
}

abstract final class _Id {
  static final root = RouteNodeId<_BuilderLocation>();
  static final a = RouteNodeId<_BuilderLocation>();
  static final b = RouteNodeId<_BuilderLocation>();
  static final c = RouteNodeId<_BuilderLocation>();
  static final chat = RouteNodeId<_BuilderMultiShellLocation>();
}

abstract final class _PathId {
  static final root = RouteNodeId<_PathLocation>();
  static final a = RouteNodeId<_PathLocation>();
  static final b = RouteNodeId<_PathLocation>();
  static final c = RouteNodeId<_PathLocation>();
}

abstract final class _ParamId {
  static final root = RouteNodeId<_ParamRootLocation>();
  static final item = RouteNodeId<_ItemLocation>();
  static final details = RouteNodeId<_DetailLocation>();
}

abstract final class _MigratingId {
  static final root = RouteNodeId<_MigratingRootLocation>();
  static final account = RouteNodeId<_SelfBuiltAccountLocation>();
}

final _overlaySearchId = RouteNodeId<_BuilderOverlay>();

class _InitCounter extends StatefulWidget {
  final VoidCallback onInit;
  final Widget child;

  const _InitCounter({
    required this.onInit,
    required this.child,
  });

  @override
  State<_InitCounter> createState() => _InitCounterState();
}

class _InitCounterState extends State<_InitCounter> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}

class _RecordingPage extends Page<dynamic> {
  final Widget child;
  final String label;
  final List<String> events;

  const _RecordingPage({
    required this.child,
    required this.label,
    required this.events,
    super.key,
  });

  @override
  Route<dynamic> createRoute(BuildContext context) {
    return _RecordingPageRoute(page: this);
  }
}

class _RecordingPageRoute extends PageRouteBuilder<dynamic> {
  final _RecordingPage page;

  _RecordingPageRoute({
    required this.page,
  }) : super(
         settings: page,
         pageBuilder: (_, _, _) => page.child,
       );

  @override
  bool didPop(dynamic result) {
    page.events.add('didPop:${page.label}');
    return super.didPop(result);
  }

  @override
  void didComplete(dynamic result) {
    page.events.add('didComplete:${page.label}');
    super.didComplete(result);
  }
}

class _PathLocation extends Location<_PathLocation> {
  final List<PathSegment> _segments;
  final List<RouteNode> children;
  final Widget? child;
  final PageKey? pageKey;

  _PathLocation({
    required RouteNodeId<_PathLocation> id,
    required String path,
    this.child,
    this.pageKey,
    this.children = const [],
  }) : _segments = _pathSegments(path),
       super(id: id);

  @override
  void build(LocationBuilder builder) {
    for (final segment in _segments) {
      builder.pathSegment(segment);
    }
    if (pageKey != null) {
      builder.pageKey = pageKey!;
    }
    if (child != null) {
      builder.content = Content.widget(child!);
    }
    builder.children = children;
  }
}

class _WrappedRoutePageChild extends StatelessWidget {
  final RouteNode node;
  final WorkingRouterData data;
  final Widget child;

  const _WrappedRoutePageChild({
    required this.node,
    required this.data,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => child;
}

abstract class _ParamPathLocation<Self extends _ParamPathLocation<Self>>
    extends Location<Self> {
  final List<PathSegment> _segments;
  final List<RouteNode> children;

  _ParamPathLocation({
    required RouteNodeId<Self> id,
    required String path,
    this.children = const [],
  }) : _segments = _pathSegments(path),
       super(id: id);

  @override
  void build(LocationBuilder builder) {
    register(builder);
  }

  void register(
    LocationBuilder builder,
  ) {
    for (final segment in _segments) {
      builder.pathSegment(segment);
    }
    builder.content = Content.builder((_, _) => Text('$id'));
    builder.children = children;
  }
}

class _ParamRootLocation extends _ParamPathLocation<_ParamRootLocation> {
  _ParamRootLocation({
    required super.id,
    List<RouteNode> children = const [],
  }) : super(
         path: '',
         children: List.unmodifiable(children),
       );
}

class _ItemLocation extends _ParamPathLocation<_ItemLocation> {
  final idParameter = const UnboundPathParam(StringRouteParamCodec());
  final keep = const RequiredUnboundQueryParam('keep', StringRouteParamCodec());
  late final PathParam<String> boundIdParameter =
      definition.pathParameters.single as PathParam<String>;
  late final QueryParam<String> boundKeep =
      definition.queryParameters.single as QueryParam<String>;

  _ItemLocation({
    required super.id,
    List<RouteNode> children = const [],
  }) : super(
         path: 'item',
         children: List.unmodifiable(children),
       );

  @override
  void register(
    LocationBuilder builder,
  ) {
    super.register(builder);
    builder.bindParam(idParameter);
    builder.bindParam(keep);
  }
}

class _DetailLocation extends _ParamPathLocation<_DetailLocation> {
  _DetailLocation({
    required super.id,
    required super.path,
  });

  @override
  void register(
    LocationBuilder builder,
  ) {
    super.register(builder);
    builder.stringQueryParam('detail');
  }
}

class _MigratingRootLocation extends Location<_MigratingRootLocation> {
  final List<RouteNode> children;

  _MigratingRootLocation({
    required RouteNodeId<_MigratingRootLocation> id,
    this.children = const [],
  }) : super(id: id);

  @override
  void build(LocationBuilder builder) {
    builder.children = children;
  }
}

class _SelfBuiltAccountLocation extends Location<_SelfBuiltAccountLocation> {
  _SelfBuiltAccountLocation({
    required RouteNodeId<_SelfBuiltAccountLocation> id,
  }) : super(id: id);

  @override
  void build(LocationBuilder builder) {
    builder.pathLiteral('accounts');
    final accountId = builder.stringPathParam();
    final tab = builder.stringQueryParam('tab');
    builder.content = Content.builder((context, data) {
      return Text(
        '${data.param(accountId)}:${data.param(tab)}',
      );
    });
  }
}

class _BuilderLocation extends Location<_BuilderLocation> {
  final void Function(LocationBuilder builder, _BuilderLocation location)
  _build;

  _BuilderLocation({
    required super.id,
    super.parentRouterKey,
    required void Function(LocationBuilder builder, _BuilderLocation location)
    build,
  }) : _build = build;

  @override
  void build(LocationBuilder builder) {
    _build(builder, this);
  }
}

class _BuilderOverlay extends AbstractOverlay<_BuilderOverlay> {
  final BuildOverlay<_BuilderOverlay> _build;

  _BuilderOverlay({
    required super.id,
    super.parentRouterKey,
    required BuildOverlay<_BuilderOverlay> build,
  }) : _build = build;

  @override
  void build(OverlayBuilder builder) {
    _build(builder, this);
  }
}

class _BuilderScope extends Scope<_BuilderScope> {
  final void Function(ScopeBuilder builder, _BuilderScope scope) _build;

  _BuilderScope({
    required void Function(ScopeBuilder builder, _BuilderScope scope) build,
  }) : _build = build;

  @override
  void build(ScopeBuilder builder) {
    _build(builder, this);
  }
}

class _BuilderShellLocation extends ShellLocation<_BuilderShellLocation> {
  final void Function(
    ShellLocationBuilder builder,
    _BuilderShellLocation location,
    WorkingRouterKey routerKey,
  )
  _build;

  _BuilderShellLocation({
    super.navigatorEnabled,
    required void Function(
      ShellLocationBuilder builder,
      _BuilderShellLocation location,
      WorkingRouterKey routerKey,
    )
    build,
  }) : _build = build;

  @override
  void build(ShellLocationBuilder builder) {
    _build(builder, this, routerKey);
  }
}

class _BuilderMultiShellLocation
    extends MultiShellLocation<_BuilderMultiShellLocation> {
  final void Function(
    MultiShellLocationBuilder builder,
    _BuilderMultiShellLocation location,
    MultiShellSlot contentSlot,
  )
  _build;

  _BuilderMultiShellLocation({
    super.id,
    super.navigatorEnabled,
    required void Function(
      MultiShellLocationBuilder builder,
      _BuilderMultiShellLocation location,
      MultiShellSlot contentSlot,
    )
    build,
  }) : _build = build;

  @override
  void build(MultiShellLocationBuilder builder) {
    _build(builder, this, contentSlot);
  }
}

class _BuilderMultiShell extends MultiShell {
  _BuilderMultiShell({
    super.navigatorEnabled,
    required super.build,
  });
}

class _ChannelLocation extends Location<_ChannelLocation> {
  late final PathParam<String> channelId;

  _ChannelLocation({
    super.parentRouterKey,
  });

  @override
  void build(LocationBuilder builder) {
    builder.pathLiteral('channel');
    channelId = builder.stringPathParam();
    builder.content = Content.builder((context, data) {
      return Text('channel:${data.param(channelId)}');
    });
  }
}

List<PathSegment> _pathSegments(String path) {
  final normalizedPath = path.startsWith('/') ? path.substring(1) : path;
  if (normalizedPath.isEmpty) {
    return const [];
  }

  return normalizedPath
      .split('/')
      .map((segment) {
        if (segment.startsWith(':')) {
          throw UnsupportedError(
            'Use a PathParam field instead of inline dynamic path segments.',
          );
        }
        return LiteralPathSegment(segment);
      })
      .toList(growable: false);
}
