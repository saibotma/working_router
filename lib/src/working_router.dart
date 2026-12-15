import 'dart:async';

import 'package:fast_immutable_collections/fast_immutable_collections.dart';
import 'package:flutter/material.dart';
import 'package:meta/meta.dart';
import 'package:working_router/src/inherited_working_router.dart';
import 'package:working_router/src/logging.dart';
import 'package:working_router/src/working_router_delegate.dart';
import 'package:working_router/working_router.dart';

/// Rebuilds the top-level route tree for a router instance.
///
/// This callback is used at startup and again on [WorkingRouter.refresh] so the
/// runtime tree can react to changing application state such as permissions.
typedef BuildRouteNodes =
    List<RouteNode> Function(WorkingRouterKey rootRouterKey);

class WorkingRouter extends ChangeNotifier
    implements
        RouterConfig<WorkingRouteConfiguration>,
        WorkingRouterDataSailor {
  /// Does not notify widgets at all.
  /// This is meant to be used for one off calls to the router,
  /// and not rebuilding a widget based router data changes.
  /// Use [WorkingRouterData.of] for this instead.
  static WorkingRouterDataSailor of(
    BuildContext context,
  ) {
    final inheritedWidget = context
        .dependOnInheritedWidgetOfExactType<InheritedWorkingRouter>();
    return inheritedWidget!.sailor;
  }

  late final WorkingRouterDelegate _rootDelegate;
  final WorkingRouteInformationParser _informationParser =
      WorkingRouteInformationParser();
  late final WorkingRouteInformationProvider _informationProvider =
      WorkingRouteInformationProvider(
        initialRouteInformation: RouteInformation(
          // ignore: deprecated_member_use
          uri: Uri.parse(
            WidgetsBinding.instance.platformDispatcher.defaultRouteName,
          ),
        ),
        consumeReplaceBrowserHistory: _consumeReplaceBrowserHistoryReport,
      );
  final RootBackButtonDispatcher _backButtonDispatcher =
      RootBackButtonDispatcher();
  final GlobalKey<NavigatorState> _rootNavigatorKey;
  final WorkingRouterKey _rootRouterKey = WorkingRouterKey();

  late IList<RouteNode> _routeNodeTree;
  final Map<LocationObserverState, _LocationObserverRegistration> _observers =
      {};
  final List<WorkingRouterDelegate> _nestedDelegates = [];

  /// Counter to track routing requests and prevent race conditions.
  /// Each routing request captures this value at start; if a newer request
  /// starts before async `canLeave` checks complete, older requests
  /// are discarded.
  int _routingVersion = 0;

  /// Whether [_resolveTransition] is running.
  ///
  /// The transition resolver must not start a navigation, but reading
  /// application state there can synchronously notify a listener that calls
  /// [revalidate]. Such a revalidation is deferred until the resolving
  /// attempt has settled, see [_needsRevalidation].
  bool _isResolvingTransition = false;

  /// Whether [revalidate] was called while a transition was resolving and
  /// still has to run.
  bool _needsRevalidation = false;

  /// The routing version of the attempt that waits for a
  /// [LocationObserver.canLeave] guard.
  ///
  /// While that attempt is current, a deferred revalidation waits until it
  /// settles, so that the revalidation cannot supersede it.
  int? _guardedRoutingVersion;

  /// Whether a navigation started while the transition resolver runs fails
  /// an assertion.
  ///
  /// Tests turn it off to exercise release builds, which have no assertions.
  @visibleForTesting
  bool debugAssertNoNavigationWhileResolving = true;

  /// Whether the next route information report replaces the current browser
  /// history entry instead of adding one.
  ///
  /// [WorkingRouteInformationProvider] consumes it with the report that
  /// follows a commit, or, for route information, the report that Flutter's
  /// [Router] makes after processing it. Commits only ever set it, so that
  /// one report covering several commits replaces the entry if any of them
  /// asked for it.
  bool _replaceNextBrowserHistoryReport = false;

  @Deprecated(
    "Don't use this property directly. "
    "Get is using the data getter. Set it using _updateData.",
  )
  WorkingRouterData? _data;

  final TransitionResolver? _transitionResolver;
  final TransitionCompletedCallback? _onTransitionCompleted;
  final int _redirectLimit;

  /// Rebuilds the routing tree used by this router instance.
  ///
  /// The callback receives the stable root [WorkingRouterKey] so callers can
  /// explicitly thread it into locations that need to target the root router.
  ///
  /// When using `@RouteNodes`, pass a closure here that builds the same route
  /// tree shape as the annotated generator entrypoint.
  final BuildRouteNodes buildRouteNodes;

  /// Wraps the widget child of every page produced by a route node.
  ///
  /// This includes locations, shells, multi-shells, overlays, and default
  /// shell or slot pages. A node that produces multiple pages, such as a shell
  /// location with an inner default page, is passed to this callback once for
  /// each page child.
  final RoutePageChildWrapper? wrapPageChild;

  WorkingRouter({
    required this.buildRouteNodes,
    required Widget noContentWidget,
    Widget Function(BuildContext context, Widget child)? wrapNavigator,
    this.wrapPageChild,
    TransitionResolver? resolveTransition,
    TransitionCompletedCallback? onTransitionCompleted,
    int redirectLimit = 5,
    GlobalKey<NavigatorState>? navigatorKey,
  }) : assert(redirectLimit > 0, 'redirectLimit must be greater than 0.'),
       _rootNavigatorKey =
           navigatorKey ?? GlobalKey<NavigatorState>(debugLabel: 'root'),
       _transitionResolver = resolveTransition,
       _onTransitionCompleted = onTransitionCompleted,
       _redirectLimit = redirectLimit {
    _routeNodeTree = _buildRouteNodeTree();
    _rootDelegate = WorkingRouterDelegate(
      debugLabel: "root",
      isRootDelegate: true,
      router: this,
      noContentWidget: noContentWidget,
      wrapNavigator: wrapNavigator,
      navigatorKey: _rootNavigatorKey,
      routerKey: _rootRouterKey,
    );
  }

  /// This is mainly provided so that [WorkingRouter] can implement
  /// [WorkingRouterDataSailor]. In almost all other cases [nullableData]
  /// should be used.
  @override
  @protected
  // ignore: deprecated_member_use_from_same_package
  WorkingRouterData get data => _data!;

  @override
  RouteTarget get routeTarget {
    final configuration = _configurationFromData(data);
    return StaticRouteTarget(
      configuration.uri,
      hiddenPathSegments: configuration.hiddenPathSegments,
      hiddenQueryParameters: configuration.hiddenQueryParameters,
    );
  }

  // ignore: deprecated_member_use_from_same_package
  WorkingRouterData? get nullableData => _data;

  WorkingRouteConfiguration? get nullableConfiguration {
    final data = nullableData;
    if (data == null) {
      return null;
    }
    return _configurationFromData(data);
  }

  @override
  BackButtonDispatcher get backButtonDispatcher => _backButtonDispatcher;

  @override
  RouteInformationParser<WorkingRouteConfiguration>?
  get routeInformationParser => _informationParser;

  @override
  RouteInformationProvider? get routeInformationProvider {
    return _informationProvider;
  }

  @override
  RouterDelegate<WorkingRouteConfiguration> get routerDelegate => _rootDelegate;

  @internal
  GlobalKey<NavigatorState> get rootNavigatorKey => _rootDelegate.navigatorKey;

  @internal
  WorkingRouterKey get rootRouterKey => _rootRouterKey;

  @internal
  bool get hasNestedDelegates => _nestedDelegates.isNotEmpty;

  /// Rebuilds the route node tree and revalidates the current route.
  ///
  /// The rebuilt tree remains speculative until the rematched route has passed
  /// transition resolution. The tree and route data are then committed
  /// together.
  ///
  /// A refresh is a [RouteTransitionPolicy.mandatory] transition, because the
  /// rebuilt tree reflects application state that has already changed.
  /// Keeping the old tree would leave the router out of sync with that state.
  /// [LocationObserver.canLeave] is therefore not consulted for removed
  /// locations, while [LocationObserver.afterLeave] still runs after the
  /// commit. The transition resolver may allow the rematched route or redirect
  /// it, but returning [BlockTransition] throws a [StateError].
  ///
  /// Refreshes that only change the layout, such as for a new screen size,
  /// must not remove locations that hold state. Keep the type, `id`, and
  /// `localId` of such locations stable across layouts so that they survive
  /// the refresh.
  ///
  /// Like the other navigation methods, [refresh] must not be called while
  /// the transition resolver runs, see [TransitionResolver].
  void refresh() {
    _debugAssertNotResolvingTransition('refresh()');
    final routeNodeTree = _buildRouteNodeTree();
    final currentData = nullableData;
    if (currentData == null) {
      ++_routingVersion;
      _routeNodeTree = routeNodeTree;
      for (final delegate in [_rootDelegate, ..._nestedDelegates]) {
        delegate.refresh();
      }
      return;
    }

    _routeTo(
      targetData: _buildDataForConfiguration(
        _configurationFromData(currentData),
        routeNodeTree: routeNodeTree,
      ),
      trigger: .revalidation,
      policy: .mandatory,
      stagedRouteNodeTree: routeNodeTree,
    );
  }

  /// Rechecks the current route against the latest transition resolver state.
  ///
  /// The complete current route configuration is retained, including hidden
  /// path segments and query parameters.
  ///
  /// Call it whenever state that the transition resolver reads has changed,
  /// like marking something as needing a rebuild. When no transition is
  /// resolving, it revalidates synchronously. When the transition resolver
  /// is running, for example because reading state in it synchronously
  /// notified a listener that calls this method, the revalidation is
  /// deferred instead of interrupting the resolving attempt. It then runs
  /// once that attempt has settled: when it has committed, completed
  /// unchanged, or been blocked, or, when it waits for
  /// [LocationObserver.canLeave] guards, once a guard has declined it, it
  /// has committed, or a newer navigation has superseded it. Several calls
  /// during one resolution run as one revalidation.
  ///
  /// A revalidation that keeps the current route, or that the resolver
  /// blocks, does not supersede an attempt that waits for a
  /// [LocationObserver.canLeave] guard. Only a revalidation that redirects
  /// away from the current route supersedes it.
  ///
  /// Does nothing before the router has a current route.
  void revalidate() {
    if (_isResolvingTransition) {
      _needsRevalidation = true;
      return;
    }
    final currentData = nullableData;
    if (currentData == null) {
      return;
    }
    _routeTo(
      targetData: _buildDataForConfiguration(
        _configurationFromData(currentData),
      ),
      trigger: .revalidation,
    );
  }

  IList<RouteNode> _buildRouteNodeTree() {
    final nodes = buildRouteNodes(_rootRouterKey);
    return nodes.toIList();
  }

  @override
  void routeToStatic(
    Uri uri, {
    IList<String> hiddenPathSegments = const IListConst([]),
    IMap<String, String> hiddenQueryParameters = const IMapConst({}),
  }) {
    routeTo(
      StaticRouteTarget(
        uri,
        hiddenPathSegments: hiddenPathSegments,
        hiddenQueryParameters: hiddenQueryParameters,
      ),
    );
  }

  @override
  void routeTo(RouteTarget target) {
    _routeTo(
      targetData: _buildDataForTarget(
        target,
        currentData: nullableData,
      ),
      trigger: .programmatic,
    );
  }

  @internal
  void routeToConfigurationFromRouteInformation(
    WorkingRouteConfiguration configuration,
  ) {
    _routeTo(
      targetData: _buildDataForConfiguration(configuration),
      trigger: .routeInformation,
    );
  }

  @override
  void routeToId(
    AnyRouteNodeId id, {
    WritePathParameters? writePathParameters,
    WriteQueryParameters? writeQueryParameters,
  }) {
    routeTo(
      IdRouteTarget(
        id,
        writePathParameters: writePathParameters,
        writeQueryParameters: writeQueryParameters,
      ),
    );
  }

  @override
  void routeToChildWhere(
    bool Function(AnyLocation location) predicate, {
    WritePathParameters? writePathParameters,
    WriteQueryParameters? writeQueryParameters,
  }) {
    routeTo(
      FirstChildRouteTarget(
        predicate,
        writePathParameters: writePathParameters,
        writeQueryParameters: writeQueryParameters,
      ),
    );
  }

  @override
  void routeToChild<T>({
    WritePathParameters? writePathParameters,
    WriteQueryParameters? writeQueryParameters,
  }) {
    routeToChildWhere(
      (it) => it is T,
      writePathParameters: writePathParameters,
      writeQueryParameters: writeQueryParameters,
    );
  }

  @override
  void routeBack() {
    _routeBackUntil((it) => !it.shouldBeSkippedOnRouteBack);
  }

  /// Routes back within the navigator identified by [routerKey].
  ///
  /// Nested routers expose this through [NestedWorkingRouterSailor.routeBack],
  /// so `WorkingRouter.of(context).routeBack()` naturally removes the last
  /// active location owned by the nearest nested navigator. If that navigator
  /// has no active location, this falls back to the normal global [routeBack].
  void routeBackInNavigator(WorkingRouterKey routerKey) {
    // Asserted here as well, because some cases return without routing.
    _debugAssertNotResolvingTransition('routeBackInNavigator');
    final data = nullableData;
    if (data == null) {
      return;
    }
    final node = _rootDelegate.lastNodeForRouterKey(data, routerKey);
    if (node == null) {
      routeBack();
      return;
    }

    final overlay = _activeOverlayForNode(data, node);
    if (overlay != null) {
      _routeTo(
        targetData: _buildData(
          routeNodes: data.routeNodes,
          pathParameters: data.pathParameters,
          queryParameters: _resetOverlayConditions(
            data.queryParameters,
            overlay: overlay,
          ),
        ),
        trigger: .programmatic,
      );
      return;
    }

    final locationIndex = data.routeNodes.indexWhere(
      (current) => identical(current, node),
    );
    if (locationIndex == -1) {
      return;
    }

    final newNodes = _trimTrailingScopes(
      data.routeNodes.take(locationIndex).toIList(),
    );
    if (newNodes.locations.length == data.routeNodes.locations.length) {
      return;
    }
    if (newNodes.locations.isEmpty) {
      routeBack();
      return;
    }

    final newPathRouteNodes = newNodes.pathRouteNodes;
    final newPathParameters = data.pathParameters.keepKeys({
      for (final element in newPathRouteNodes)
        ...element.path.whereType<PathParam<dynamic>>().map(
          (it) => it.unboundParam,
        ),
    });
    final retainedQueryParameters = data.queryParameters.keepKeys(
      newPathRouteNodes
          .expand((element) => element.queryParameters.map((it) => it.name))
          .toSet(),
    );
    _routeTo(
      targetData: _buildData(
        routeNodes: newNodes,
        pathParameters: newPathParameters,
        queryParameters: retainedQueryParameters,
      ),
      trigger: .programmatic,
    );
  }

  @override
  void routeBackFrom(AnyLocation fromLocation) {
    _routeBackUntil(
      (it) => !it.shouldBeSkippedOnRouteBack,
      fromLocation: fromLocation,
    );
  }

  @override
  void routeBackUntil(bool Function(AnyLocation location) match) {
    _routeBackUntil(match);
  }

  void _routeBackUntil(
    bool Function(AnyLocation location) match, {
    AnyLocation? fromLocation,
  }) {
    // Asserted here as well, because some cases return without routing.
    _debugAssertNotResolvingTransition('a route back method');
    final data = nullableData!;
    final locations = data.routeNodes.locations;
    if (locations.length <= 1) {
      // Nothing to go back to
      return;
    }

    final startIndex = switch (fromLocation) {
      null => locations.length - 2,
      _ => _routeBackStartIndex(
        locations: locations,
        fromLocation: fromLocation,
      ),
    };
    if (startIndex < 0) {
      // No ancestor remains to route back to from the requested location.
      return;
    }

    // Start from the previous location relative to the requested back source.
    int matchIndex = -1;
    for (var i = startIndex; i >= 0; i--) {
      if (match(locations[i])) {
        matchIndex = i;
        break;
      }
    }

    if (matchIndex == -1) {
      // No matching location found
      return;
    }

    // Keep everything up to and including the matched location
    final newLocations = locations.sublist(0, matchIndex + 1);
    final newNodes = _trimNodesToLastMatchingLocation(data, newLocations.last);
    final newPathRouteNodes = newNodes.pathRouteNodes;
    final newPathParameters = data.pathParameters.keepKeys({
      for (final element in newPathRouteNodes)
        ...element.path.whereType<PathParam<dynamic>>().map(
          (it) => it.unboundParam,
        ),
    });

    final retainedQueryParameters = data.queryParameters.keepKeys(
      newPathRouteNodes
          .expand((element) => element.queryParameters.map((it) => it.name))
          .toSet(),
    );
    _routeTo(
      targetData: _buildData(
        routeNodes: newNodes,
        pathParameters: newPathParameters,
        queryParameters: retainedQueryParameters,
      ),
      trigger: .programmatic,
    );
  }

  AnyOverlay? _activeOverlayForNode(
    WorkingRouterData data,
    RouteNode node,
  ) {
    for (final overlays in data.activeOverlaysByOwner.values) {
      for (final overlay in overlays) {
        if (identical(overlay, node)) {
          return overlay;
        }
      }
    }
    return null;
  }

  int _routeBackStartIndex({
    required IList<AnyLocation> locations,
    required AnyLocation fromLocation,
  }) {
    for (var i = locations.length - 1; i >= 0; i--) {
      if (identical(locations[i], fromLocation)) {
        return i - 1;
      }
    }
    return -1;
  }

  /// Runs one navigation attempt.
  ///
  /// The attempt resolves its destination synchronously, then waits for the
  /// leave guards of a standard transition, and finally commits. It completes
  /// either when it commits or, without a commit, when its resolved data
  /// equals the current data. Only completed attempts are reported to
  /// [_onTransitionCompleted].
  ///
  /// A revalidation that [revalidate] deferred while this attempt was
  /// resolving runs when this method returns, unless the attempt waits for
  /// leave guards; then it runs once the attempt has settled.
  void _routeTo({
    required WorkingRouterData targetData,
    required RouteTransitionTrigger trigger,
    RouteTransitionPolicy policy = .standard,
    IList<RouteNode>? stagedRouteNodeTree,
  }) {
    _debugAssertNotResolvingTransition('a route method');
    try {
      _startTransitionAttempt(
        targetData: targetData,
        trigger: trigger,
        policy: policy,
        stagedRouteNodeTree: stagedRouteNodeTree,
      );
    } finally {
      _runDeferredRevalidation();
    }
  }

  void _startTransitionAttempt({
    required WorkingRouterData targetData,
    required RouteTransitionTrigger trigger,
    required RouteTransitionPolicy policy,
    required IList<RouteNode>? stagedRouteNodeTree,
  }) {
    // A revalidation proposes the current route. When it keeps that route or
    // is blocked, nothing has changed, so it must not supersede an attempt
    // that waits for its leave guards. Other attempts express a newer
    // navigation intent and supersede it even when they change nothing.
    final isRevalidation = trigger == RouteTransitionTrigger.revalidation;
    // Captured before resolving, so that a navigation started from the
    // resolver, which only release builds allow, supersedes this attempt.
    final versionBeforeResolving = isRevalidation
        ? _routingVersion
        : ++_routingVersion;
    final oldData = nullableData;

    final resolvedTransition = _resolveTransitionGuarded(
      oldData: oldData,
      initialData: targetData,
      initialTrigger: trigger,
      initialPolicy: policy,
      routeNodeTree: stagedRouteNodeTree ?? _routeNodeTree,
    );
    if (resolvedTransition == null) {
      return;
    }
    final resolvedData = resolvedTransition.data;
    final changed = oldData != resolvedData || stagedRouteNodeTree != null;
    final transition = RouteTransition(
      from: oldData != null && oldData.routeNodes.isNotEmpty ? oldData : null,
      to: resolvedData,
      trigger: trigger,
      policy: resolvedTransition.policy,
      redirects: resolvedTransition.redirects,
      changed: changed,
    );
    // Flutter's Router reports the committed route right after it processed
    // route information: before an asynchronous leave guard completes, and
    // also when the attempt commits nothing. For a redirect, that report must
    // already replace the entry of the redirected URI, or it would push a new
    // entry above it and leave the redirected URI as a back target. A later
    // commit sets the flag again for its own report. Other attempts produce
    // no report before they commit, so only route information sets it here.
    if (trigger == RouteTransitionTrigger.routeInformation &&
        transition.redirects.isNotEmpty) {
      _replaceNextBrowserHistoryReport = true;
    }
    if (!changed) {
      _notifyTransitionCompleted(transition);
      return;
    }
    final myVersion =
        isRevalidation && _routingVersion == versionBeforeResolving
        ? ++_routingVersion
        : versionBeforeResolving;

    final leavingObservers = _snapshotLeavingObservers(
      oldLocations: oldData?.routeNodes.locations,
      newLocations: resolvedData.routeNodes.locations,
    );

    unawaited(
      _runTransitionAttempt(
        routingVersion: myVersion,
        transition: transition,
        oldData: oldData,
        leavingObservers: leavingObservers,
        stagedRouteNodeTree: stagedRouteNodeTree,
      ).catchError((Object error, StackTrace stackTrace) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'working_router',
            context: ErrorDescription(
              'while resolving a route transition and its '
              'LocationObserver.canLeave callbacks',
            ),
          ),
        );
      }),
    );
  }

  /// Runs a revalidation that [revalidate] deferred while a transition was
  /// resolving.
  ///
  /// The revalidation runs through [_routeTo] again, which runs a
  /// revalidation deferred during its own resolution in turn. Each deferral
  /// needs a new [revalidate] call, so this does not loop on its own.
  void _runDeferredRevalidation() {
    // A navigation started from the resolver, which only release builds
    // allow, finishes while the outer resolution still runs. The deferred
    // revalidation then waits for that outer resolution. It also waits for
    // the current attempt's leave guards, see _guardedRoutingVersion.
    if (!_needsRevalidation ||
        _isResolvingTransition ||
        _guardedRoutingVersion == _routingVersion) {
      return;
    }
    _needsRevalidation = false;
    revalidate();
  }

  /// Runs [_resolveTransition] and records that it is running, so that
  /// [revalidate] is deferred and navigation methods fail an assertion.
  ({
    WorkingRouterData data,
    RouteTransitionPolicy policy,
    IList<RouteRedirect> redirects,
  })?
  _resolveTransitionGuarded({
    required WorkingRouterData? oldData,
    required WorkingRouterData initialData,
    required RouteTransitionTrigger initialTrigger,
    required RouteTransitionPolicy initialPolicy,
    required IList<RouteNode> routeNodeTree,
  }) {
    final wasResolvingTransition = _isResolvingTransition;
    _isResolvingTransition = true;
    try {
      return _resolveTransition(
        oldData: oldData,
        initialData: initialData,
        initialTrigger: initialTrigger,
        initialPolicy: initialPolicy,
        routeNodeTree: routeNodeTree,
      );
    } finally {
      _isResolvingTransition = wasResolvingTransition;
    }
  }

  void _debugAssertNotResolvingTransition(String method) {
    assert(
      !debugAssertNoNavigationWhileResolving || !_isResolvingTransition,
      'WorkingRouter: $method was called while the transition resolver was '
      'running. resolveTransition must not start a navigation; return a '
      'RedirectTransition instead. To recheck the current route after state '
      'changed, call revalidate(), which is deferred until the resolving '
      'attempt has settled.',
    );
  }

  bool _shouldReplaceBrowserHistoryReport(RouteTransition transition) {
    final RouteTransition(:from, :to) = transition;
    return (from?.routeNodes.replacesBrowserHistory ?? false) ||
        to.routeNodes.replacesBrowserHistory ||
        _redirectReplacesBrowserHistory(transition);
  }

  /// Whether the redirects of [transition] replace the browser history entry
  /// of the URI they redirected away from, like a server redirect does.
  ///
  /// Route information, such as a typed URL, a deep link, or browser back and
  /// forward, already has its own browser history entry, and a revalidation
  /// redirects away from the route of the current entry. Keeping those
  /// entries would make browser back return to a URI that only redirects
  /// again. A programmatic attempt has no entry of its own until it commits,
  /// so its redirected-from routes never reach the history, and its final
  /// route adds an entry as usual.
  bool _redirectReplacesBrowserHistory(RouteTransition transition) {
    if (transition.redirects.isEmpty) {
      return false;
    }
    return switch (transition.trigger) {
      .routeInformation || .revalidation => true,
      .programmatic || .redirect => false,
    };
  }

  bool _consumeReplaceBrowserHistoryReport() {
    final replace = _replaceNextBrowserHistoryReport;
    _replaceNextBrowserHistoryReport = false;
    return replace;
  }

  /// Waits for the leave guards of [transition] and commits it, then runs a
  /// revalidation that was deferred until the attempt settled.
  Future<void> _runTransitionAttempt({
    required int routingVersion,
    required RouteTransition transition,
    required WorkingRouterData? oldData,
    required List<_LocationObserverSnapshot> leavingObservers,
    required IList<RouteNode>? stagedRouteNodeTree,
  }) async {
    try {
      await _guardAndCommitTransition(
        routingVersion: routingVersion,
        transition: transition,
        oldData: oldData,
        leavingObservers: leavingObservers,
        stagedRouteNodeTree: stagedRouteNodeTree,
      );
    } finally {
      if (_guardedRoutingVersion == routingVersion) {
        _guardedRoutingVersion = null;
      }
      _runDeferredRevalidation();
    }
  }

  Future<void> _guardAndCommitTransition({
    required int routingVersion,
    required RouteTransition transition,
    required WorkingRouterData? oldData,
    required List<_LocationObserverSnapshot> leavingObservers,
    required IList<RouteNode>? stagedRouteNodeTree,
  }) async {
    if (transition.policy == RouteTransitionPolicy.standard) {
      for (final observer in leavingObservers) {
        if (routingVersion != _routingVersion) {
          return;
        }

        final canLeave = observer.canLeave;
        if (canLeave != null) {
          _guardedRoutingVersion = routingVersion;
          if (!await canLeave()) {
            return;
          }
        }

        if (routingVersion != _routingVersion) {
          return;
        }
      }
    }

    if (routingVersion != _routingVersion) {
      return;
    }

    // Keep a pending replacement: Flutter's Router merges the commits of one
    // frame into a single report, and a later commit in that frame, such as a
    // navigation from onTransitionCompleted, must not turn it into a push.
    _replaceNextBrowserHistoryReport =
        _replaceNextBrowserHistoryReport ||
        _shouldReplaceBrowserHistoryReport(transition);
    if (stagedRouteNodeTree != null) {
      _routeNodeTree = stagedRouteNodeTree;
    }
    _logTransition(transition, from: oldData);
    _updateData(transition.to);

    if (stagedRouteNodeTree != null) {
      for (final delegate in [_rootDelegate, ..._nestedDelegates]) {
        delegate.refresh();
      }
    }

    _notifyObserversAfterLeave(
      observers: leavingObservers,
      transition: transition,
    );
    _notifyTransitionCompleted(transition);

    final oldLocations = oldData?.routeNodes.locations;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _notifyObserversAfterRouteChange(
        oldLocations: oldLocations,
        newLocations: transition.to.routeNodes.locations,
      );
    });
  }

  List<_LocationObserverSnapshot> _snapshotLeavingObservers({
    required IList<AnyLocation>? oldLocations,
    required IList<AnyLocation> newLocations,
  }) {
    if (oldLocations == null || oldLocations.isEmpty) {
      return const [];
    }

    final candidates =
        <
          ({int registrationOrder, _LocationObserverRegistration registration})
        >[];
    var registrationOrder = 0;
    for (final registration in _observers.values) {
      if (registration.state.mounted &&
          oldLocations.contains(registration.location) &&
          !newLocations.contains(registration.location)) {
        candidates.add((
          registrationOrder: registrationOrder,
          registration: registration,
        ));
      }
      registrationOrder += 1;
    }
    candidates.sort((left, right) {
      final leftDepth = oldLocations.indexOf(left.registration.location);
      final rightDepth = oldLocations.indexOf(right.registration.location);
      final depthComparison = rightDepth.compareTo(leftDepth);
      if (depthComparison != 0) {
        return depthComparison;
      }
      return right.registrationOrder.compareTo(left.registrationOrder);
    });

    return candidates
        .map(
          (candidate) => _LocationObserverSnapshot(
            canLeave: candidate.registration.state.widget.canLeave,
            afterLeave: candidate.registration.state.widget.afterLeave,
          ),
        )
        .toList(growable: false);
  }

  void _notifyObserversAfterLeave({
    required List<_LocationObserverSnapshot> observers,
    required RouteTransition transition,
  }) {
    for (final observer in observers) {
      final afterLeave = observer.afterLeave;
      if (afterLeave == null) {
        continue;
      }
      _runReportingErrors(
        () => afterLeave(transition),
        context: 'while running a LocationObserver.afterLeave callback',
      );
    }
  }

  void _notifyTransitionCompleted(RouteTransition transition) {
    final onTransitionCompleted = _onTransitionCompleted;
    if (onTransitionCompleted == null) {
      return;
    }
    _runReportingErrors(
      () => onTransitionCompleted(this, transition),
      context: 'while running WorkingRouter.onTransitionCompleted',
    );
  }

  /// Starts [callback] synchronously and reports its errors instead of
  /// propagating them, because the attempt that triggered it has already
  /// completed and must not be affected by a failing application callback.
  void _runReportingErrors(
    // ignore: avoid_futureor_void
    FutureOr<void> Function() callback, {
    required String context,
  }) {
    unawaited(
      Future<void>.sync(callback).catchError((
        Object error,
        StackTrace stackTrace,
      ) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'working_router',
            context: ErrorDescription(context),
          ),
        );
      }),
    );
  }

  ({
    WorkingRouterData data,
    RouteTransitionPolicy policy,
    IList<RouteRedirect> redirects,
  })?
  _resolveTransition({
    required WorkingRouterData? oldData,
    required WorkingRouterData initialData,
    required RouteTransitionTrigger initialTrigger,
    required RouteTransitionPolicy initialPolicy,
    required IList<RouteNode> routeNodeTree,
  }) {
    final resolveTransition = _transitionResolver;
    if (resolveTransition == null) {
      return (
        data: initialData,
        policy: initialPolicy,
        redirects: const IListConst([]),
      );
    }

    var currentData = initialData;
    var currentTrigger = initialTrigger;
    var currentPolicy = initialPolicy;
    final redirects = <RouteRedirect>[];
    final visitedUris = <Uri>{currentData.uri};
    final transitionFrom = oldData != null && oldData.routeNodes.isNotEmpty
        ? oldData
        : null;

    while (true) {
      final decision = resolveTransition(
        this,
        TransitionRequest(
          from: transitionFrom,
          to: currentData,
          trigger: currentTrigger,
          policy: currentPolicy,
        ),
      );

      switch (decision) {
        case AllowTransition():
          return (
            data: currentData,
            policy: currentPolicy,
            redirects: redirects.toIList(),
          );
        case BlockTransition():
          if (currentPolicy == RouteTransitionPolicy.mandatory) {
            throw StateError(
              'A mandatory transition to ${currentData.uri} was blocked by '
              'the route transition resolver.',
            );
          }
          return null;
        case RedirectTransition(:final to, :final policy, :final cause):
          if (policy == RouteTransitionPolicy.mandatory) {
            currentPolicy = RouteTransitionPolicy.mandatory;
          }

          // Re-run the resolver for redirect targets so multi-hop redirects
          // like `/a -> /b -> /c` can resolve step by step.
          if (redirects.length >= _redirectLimit) {
            throw StateError(
              'Redirect limit of $_redirectLimit exceeded while resolving '
              'transition to ${initialData.uri}.',
            );
          }
          final previousData = currentData;
          currentData = _buildDataForTarget(
            to,
            currentData: currentData,
            retainSharedQueryParameters: false,
            routeNodeTree: routeNodeTree,
          );
          redirects.add(
            RouteRedirect(from: previousData, to: currentData, cause: cause),
          );

          if (currentData.uri == previousData.uri) {
            return (
              data: currentData,
              policy: currentPolicy,
              redirects: redirects.toIList(),
            );
          }

          if (!visitedUris.add(currentData.uri)) {
            throw StateError(
              'Redirect loop detected while resolving transition to '
              '${initialData.uri}. Looping URI: ${currentData.uri}',
            );
          }
          currentTrigger = RouteTransitionTrigger.redirect;
      }
    }
  }

  WorkingRouterData _buildDataForUri(
    Uri uri, {
    IList<RouteNode>? routeNodeTree,
  }) {
    final queryParameters = uri.queryParameters.toIMap();
    final matchResult = (routeNodeTree ?? _routeNodeTree).match(
      uri.pathSegments.toIList(),
      queryParameters: queryParameters,
    );
    if (matchResult.isEmpty) {
      return WorkingRouterData(
        uri: uri,
        routeNodes: const IListConst([]),
        activeOverlaysByOwner: const IMapConst({}),
        pathParameters: const IMapConst({}),
        queryParameters: const IMapConst({}),
      );
    }

    return _buildData(
      routeNodes: matchResult.routeNodes,
      pathParameters: matchResult.pathParameters,
      queryParameters: queryParameters,
    );
  }

  WorkingRouterData _buildDataForConfiguration(
    WorkingRouteConfiguration configuration, {
    IList<RouteNode>? routeNodeTree,
  }) {
    return _buildDataForUri(
      configuration.matchingUri,
      routeNodeTree: routeNodeTree,
    );
  }

  Uri _matchingUri({
    required Uri uri,
    required IList<String> hiddenPathSegments,
    required IMap<String, String> hiddenQueryParameters,
  }) {
    final queryParameters = {
      ...hiddenQueryParameters.unlock,
      ...uri.queryParameters,
    };
    final pathSegments = [...uri.pathSegments, ...hiddenPathSegments];
    final path = pathSegments.isEmpty
        ? uri.path
        : '${uri.path.startsWith('/') ? '/' : ''}${pathSegments.join('/')}';
    return uri.replace(
      path: path,
      queryParameters: queryParameters.isEmpty ? null : queryParameters,
    );
  }

  WorkingRouterData _buildDataForTarget(
    RouteTarget target, {
    required WorkingRouterData? currentData,
    bool retainSharedQueryParameters = true,
    IList<RouteNode>? routeNodeTree,
  }) {
    final effectiveRouteNodeTree = routeNodeTree ?? _routeNodeTree;
    switch (target) {
      case StaticRouteTarget(
        :final uri,
        :final hiddenPathSegments,
        :final hiddenQueryParameters,
      ):
        return _buildDataForUri(
          _matchingUri(
            uri: uri,
            hiddenPathSegments: hiddenPathSegments,
            hiddenQueryParameters: hiddenQueryParameters,
          ),
          routeNodeTree: effectiveRouteNodeTree,
        );
      case NavigatorConstrainedRouteTarget(
        :final target,
        :final locationId,
        :final fallback,
      ):
        final targetData = _buildDataForTarget(
          target,
          currentData: currentData,
          retainSharedQueryParameters: retainSharedQueryParameters,
          routeNodeTree: effectiveRouteNodeTree,
        );
        return _dataConstrainedToNavigator(
              targetData,
              locationId: locationId,
            ) ??
            _buildDataForTarget(
              fallback,
              currentData: currentData,
              retainSharedQueryParameters: retainSharedQueryParameters,
              routeNodeTree: effectiveRouteNodeTree,
            );
      case BaseAppendedRouteTarget(
        base: IdRouteBase(
          :final id,
          :final writePathParameters,
          :final writeQueryParameters,
        ),
        :final relativeUri,
      ):
        return _buildDataForBaseAppendedUri(
          base: IdRouteBase(
            id,
            writePathParameters: writePathParameters,
            writeQueryParameters: writeQueryParameters,
          ),
          relativeUri: relativeUri,
          routeNodeTree: effectiveRouteNodeTree,
        );
      case ScopedRouteTarget(:final base, :final fallback):
        final (:routeNodes, :pathParameters) = _resolveRouteBasePrefix(
          base,
          routeNodeTree: effectiveRouteNodeTree,
        );
        if (currentData != null &&
            _isInsideScope(
              currentData,
              scopeRouteNodes: routeNodes,
              scopePathParameters: pathParameters,
            )) {
          return _buildData(
            routeNodes: currentData.routeNodes,
            pathParameters: currentData.pathParameters.addAll(pathParameters),
            queryParameters: _mergeQueryParameterWrites(
              initialQueryParameters: currentData.queryParameters,
              nodes: routeNodes.pathRouteNodes,
              writeQueryParameters: base.writeQueryParameters,
            ),
          );
        }
        return _buildDataForTarget(
          fallback,
          currentData: currentData,
          retainSharedQueryParameters: retainSharedQueryParameters,
          routeNodeTree: effectiveRouteNodeTree,
        );
      case IdRouteTarget(
        :final id,
        :final writePathParameters,
        :final writeQueryParameters,
      ):
        final matchedNodes = effectiveRouteNodeTree.matchId(id);
        final targetLocation = matchedNodes.locations.lastOrNull;
        if (targetLocation == null || targetLocation.id != id) {
          throw StateError(
            'routeToId($id) only supports ids declared on locations. '
            'The matched route node id does not belong to a location.',
          );
        }
        final matchedPathRouteNodes = matchedNodes.pathRouteNodes;
        final sharedQueryParameterKeys =
            !retainSharedQueryParameters || currentData == null
            ? <String>{}
            : currentData.routeNodes.pathRouteNodes
                  .expand(
                    (element) => element.queryParameters.map((it) => it.name),
                  )
                  .toSet()
                  .intersection(
                    matchedPathRouteNodes
                        .expand(
                          (element) =>
                              element.queryParameters.map((it) => it.name),
                        )
                        .toSet(),
                  );
        final retainedQueryParameters = retainSharedQueryParameters
            ? currentData?.queryParameters.keepKeys(
                sharedQueryParameterKeys,
              )
            : null;

        return _buildData(
          routeNodes: matchedNodes,
          pathParameters: _resolvePathParameterWrites(
            nodes: matchedPathRouteNodes,
            writePathParameters: writePathParameters,
          ).toIMap(),
          queryParameters: _mergeQueryParameterWrites(
            initialQueryParameters: retainedQueryParameters,
            nodes: matchedPathRouteNodes,
            writeQueryParameters: writeQueryParameters,
          ),
        );
      case ChildRouteTarget(
        :final start,
        :final resolveChildPathNodes,
        :final writePathParameters,
        :final writeQueryParameters,
      ):
        final data = currentData!;
        final startIndex = data.routeNodes.indexWhere(
          (node) => identical(node, start),
        );
        if (startIndex == -1) {
          final startIsInCurrentTree = effectiveRouteNodeTree.any(
            (node) => node.containsNode(start),
          );
          final reason = startIsInCurrentTree
              ? 'not part of the current active route chain'
              : 'not part of the current route-node tree';
          throw StateError(
            'Cannot route to ChildRouteTarget because its start node '
            '`${start.runtimeType}` is $reason for `${data.uri}`. '
            'This can happen when a route node is kept in widget state, a '
            'controller, a provider, or a memoized callback across '
            'WorkingRouter.refresh(). Pass route nodes from the current build '
            'callback to widgets instead, or read the current node from '
            'WorkingRouterData before building the target. If the node came '
            'directly from the current build callback, this is likely a '
            'working_router bug.',
          );
        }

        final matchedNodes = resolveChildPathNodes();
        if (matchedNodes == null || matchedNodes.isEmpty) {
          return data;
        }
        final routeNodes = data.routeNodes
            .take(startIndex + 1)
            .toIList()
            .addAll(matchedNodes);

        final queryParameters = _mergeQueryParameterWrites(
          initialQueryParameters: data.queryParameters,
          nodes: routeNodes.pathRouteNodes,
          writeQueryParameters: writeQueryParameters,
        );
        return _buildData(
          routeNodes: routeNodes,
          pathParameters: data.pathParameters.addAll(
            _resolvePathParameterWrites(
              nodes: routeNodes.pathRouteNodes,
              writePathParameters: writePathParameters,
            ).toIMap(),
          ),
          queryParameters: queryParameters,
        );
      case OverlayRouteTarget(
        :final owner,
        :final overlay,
      ):
        final data = currentData!;
        if (!data.routeNodes.any((node) => identical(node, owner))) {
          return data;
        }
        final ownerOverlays = switch (owner) {
          final PathRouteNode pathOwner => pathOwner.pathRouteOverlays,
          _ => const <AnyOverlay>[],
        };
        if (!ownerOverlays.any((node) => identical(node, overlay))) {
          return data;
        }

        var queryParameters = data.queryParameters;
        for (final condition in overlay.conditions) {
          queryParameters = _writeQueryValue(
            queryParameters,
            condition.parameter,
            condition.value,
          );
        }
        return _buildData(
          routeNodes: data.routeNodes,
          pathParameters: data.pathParameters,
          queryParameters: queryParameters,
        );
      case FirstChildRouteTarget(
        :final predicate,
        :final writePathParameters,
        :final writeQueryParameters,
      ):
        final data = currentData!;
        final currentLocation = data.leaf;
        if (currentLocation == null) {
          return data;
        }

        final matchedNodes = currentLocation.matchRelative(predicate);
        if (matchedNodes.isEmpty) {
          return data;
        }

        final routeNodes = data.routeNodes.addAll(matchedNodes);

        return _buildData(
          routeNodes: routeNodes,
          pathParameters: data.pathParameters.addAll(
            _resolvePathParameterWrites(
              nodes: routeNodes.pathRouteNodes,
              writePathParameters: writePathParameters,
            ).toIMap(),
          ),
          queryParameters: _mergeQueryParameterWrites(
            initialQueryParameters: data.queryParameters,
            nodes: routeNodes.pathRouteNodes,
            writeQueryParameters: writeQueryParameters,
          ),
        );
    }
  }

  WorkingRouterData _buildDataForBaseAppendedUri({
    required IdRouteBase base,
    required Uri relativeUri,
    required IList<RouteNode> routeNodeTree,
  }) {
    if (relativeUri.hasScheme || relativeUri.hasAuthority) {
      throw StateError(
        'RouteBase.append(...) only accepts a relative URI, but got '
        '`$relativeUri`.',
      );
    }

    final baseData = _buildDataForRouteBase(
      base,
      routeNodeTree: routeNodeTree,
    );
    final queryParameters = {
      ...baseData.queryParameters.unlock,
      ...relativeUri.queryParameters,
    };
    final basePath = baseData.routeNodes.pathRouteNodes.buildPath(
      baseData.pathParameters,
    );
    final basePathSegments = Uri(path: basePath).pathSegments;

    return _buildDataForUri(
      baseData.uri.replace(
        pathSegments: [
          ...basePathSegments,
          ...relativeUri.pathSegments,
        ],
        queryParameters: queryParameters.isEmpty ? null : queryParameters,
        fragment: relativeUri.fragment.isEmpty ? null : relativeUri.fragment,
      ),
      routeNodeTree: routeNodeTree,
    );
  }

  WorkingRouterData _buildDataForRouteBase(
    IdRouteBase base, {
    required IList<RouteNode> routeNodeTree,
  }) {
    final (:routeNodes, :pathParameters) = _resolveRouteBasePrefix(
      base,
      routeNodeTree: routeNodeTree,
    );
    final baseQueryParameters = _mergeQueryParameterWrites(
      initialQueryParameters: null,
      nodes: routeNodes.pathRouteNodes,
      writeQueryParameters: base.writeQueryParameters,
    );
    return _buildData(
      routeNodes: routeNodes,
      pathParameters: pathParameters,
      queryParameters: baseQueryParameters,
    );
  }

  ({
    IList<RouteNode> routeNodes,
    IMap<UnboundPathParam<dynamic>, String> pathParameters,
  })
  _resolveRouteBasePrefix(
    IdRouteBase base, {
    required IList<RouteNode> routeNodeTree,
  }) {
    final IdRouteBase(
      :id,
      :writePathParameters,
    ) = base;
    final matchedNodes = routeNodeTree.matchId(id);
    final baseNode = matchedNodes.lastOrNull;
    if (baseNode == null || baseNode.id != id) {
      throw StateError(
        'RouteBase.append(...) could not find a route node with id `$id`.',
      );
    }
    if (baseNode is! PathRouteNode) {
      throw StateError(
        'RouteBase.append(...) requires id `$id` to belong to a path route '
        'node, but it belongs to `${baseNode.runtimeType}`.',
      );
    }

    final matchedPathRouteNodes = matchedNodes.pathRouteNodes;
    final basePathParameters = _resolvePathParameterWrites(
      nodes: matchedPathRouteNodes,
      writePathParameters: writePathParameters,
    ).toIMap();
    return (
      routeNodes: matchedNodes,
      pathParameters: basePathParameters,
    );
  }

  bool _isInsideScope(
    WorkingRouterData currentData, {
    required IList<RouteNode> scopeRouteNodes,
    required IMap<UnboundPathParam<dynamic>, String> scopePathParameters,
  }) {
    if (scopeRouteNodes.length > currentData.routeNodes.length) {
      return false;
    }

    for (var i = 0; i < scopeRouteNodes.length; i++) {
      if (!identical(scopeRouteNodes[i], currentData.routeNodes[i])) {
        return false;
      }
    }

    for (final entry in scopePathParameters.entries) {
      if (currentData.pathParameters[entry.key] != entry.value) {
        return false;
      }
    }

    return true;
  }

  WorkingRouterData _buildData({
    required IList<RouteNode> routeNodes,
    required IMap<UnboundPathParam<dynamic>, String> pathParameters,
    required IMap<String, String> queryParameters,
  }) {
    assert(routeNodes.pathRouteNodes.isNotEmpty);

    final scopedQueryParameters = _applyNodeScopedDefaultQueryParameters(
      routeNodes: routeNodes,
      queryParameters: queryParameters,
    );
    final activeOverlaysByOwner = _activeOverlaysByOwner(
      routeNodes: routeNodes,
      queryParameters: scopedQueryParameters,
    );
    final effectiveQueryParameters = _applyOverlayConditions(
      scopedQueryParameters,
      activeOverlaysByOwner.values.expand((it) => it),
    );
    final uri = _uriFromRouteNodes(
      routeNodes: routeNodes,
      queryParameters: effectiveQueryParameters,
      pathParameters: pathParameters,
    );

    return WorkingRouterData(
      uri: uri,
      routeNodes: routeNodes,
      activeOverlaysByOwner: activeOverlaysByOwner,
      pathParameters: pathParameters,
      queryParameters: effectiveQueryParameters,
    );
  }

  IMap<String, String> _applyNodeScopedDefaultQueryParameters({
    required IList<RouteNode> routeNodes,
    required IMap<String, String> queryParameters,
  }) {
    final pathRouteNodes = routeNodes.pathRouteNodes;
    var result = queryParameters;
    for (var i = 0; i < pathRouteNodes.length - 1; i++) {
      final node = pathRouteNodes[i];
      final descendantQueryKeys = pathRouteNodes
          .skip(i + 1)
          .expand((node) => node.queryParameters.map((it) => it.name))
          .toSet();
      for (final queryParameter in node.queryParameters) {
        if (queryParameter case final DefaultQueryParam<dynamic> parameter
            when parameter.scope == QueryParamScope.node ||
                _isQueryParameterUnboundBelow(
                  pathRouteNodes,
                  startIndex: i,
                  parameter: parameter,
                )) {
          if (descendantQueryKeys.contains(parameter.name)) {
            continue;
          }
          result = _writeQueryValue(
            result,
            parameter,
            parameter.defaultValue,
          );
        }
      }
    }
    return result;
  }

  bool _isQueryParameterUnboundBelow(
    IList<PathRouteNode> pathRouteNodes, {
    required int startIndex,
    required DefaultQueryParam<dynamic> parameter,
  }) {
    return pathRouteNodes
        .skip(startIndex + 1)
        .any(
          (node) => node.unboundQueryParameters.any(
            (unboundParameter) => identical(
              unboundParameter.unboundParam,
              parameter.unboundParam,
            ),
          ),
        );
  }

  IMap<RouteNode, IList<AnyOverlay>> _activeOverlaysByOwner({
    required IList<RouteNode> routeNodes,
    required IMap<String, String> queryParameters,
  }) {
    final overlaysByOwner = <RouteNode, IList<AnyOverlay>>{};
    for (final owner in routeNodes) {
      final activeOverlays = <AnyOverlay>[];
      final ownerOverlays = switch (owner) {
        final PathRouteNode pathOwner => pathOwner.pathRouteOverlays,
        _ => const <AnyOverlay>[],
      };
      for (final overlayNode in ownerOverlays) {
        if (!_overlayConditionsMatch(overlayNode.conditions, queryParameters)) {
          continue;
        }
        activeOverlays.add(overlayNode);
      }
      if (activeOverlays.isNotEmpty) {
        overlaysByOwner[owner] = activeOverlays.toIList();
      }
    }
    return overlaysByOwner.toIMap();
  }

  IMap<String, String> _applyOverlayConditions(
    IMap<String, String> queryParameters,
    Iterable<AnyOverlay> overlays,
  ) {
    var result = queryParameters;
    for (final overlay in overlays) {
      for (final condition in overlay.conditions) {
        result = _writeQueryValue(
          result,
          condition.parameter,
          condition.value,
        );
      }
    }
    return result;
  }

  IMap<String, String> _resetOverlayConditions(
    IMap<String, String> queryParameters, {
    required AnyOverlay overlay,
  }) {
    var result = queryParameters;
    for (final condition in overlay.conditions) {
      result = _writeQueryValue(
        result,
        condition.parameter,
        condition.parameter.defaultValue,
      );
    }
    return result;
  }

  IMap<String, String> _writeQueryValue<T>(
    IMap<String, String> queryParameters,
    QueryParam<T> parameter,
    T value,
  ) {
    if (parameter case final DefaultQueryParam<T> defaultParameter) {
      if (defaultParameter.defaultValue == value) {
        return queryParameters.remove(parameter.name);
      }
    }
    return queryParameters.add(parameter.name, parameter.codec.encode(value));
  }

  void addObserver(
    LocationObserverState observer,
    AnyLocation location,
  ) {
    _observers[observer] = _LocationObserverRegistration(
      state: observer,
      location: location,
    );
  }

  void removeObserver(LocationObserverState observer) {
    _observers.remove(observer);
  }

  Uri _uriFromRouteNodes({
    required IList<RouteNode> routeNodes,
    required IMap<UnboundPathParam<dynamic>, String> pathParameters,
    required IMap<String, String> queryParameters,
  }) {
    final visibleQueryParameters = _visibleQueryParameters(
      routeNodes: routeNodes,
      queryParameters: queryParameters,
    );
    return Uri(
      path: _visiblePathRouteNodes(routeNodes).buildPath(pathParameters),
      queryParameters: visibleQueryParameters.isEmpty
          ? null
          : visibleQueryParameters.unlock,
    );
  }

  WorkingRouteConfiguration _configurationFromData(WorkingRouterData data) {
    return WorkingRouteConfiguration(
      uri: data.uri,
      hiddenPathSegments: _hiddenPathSegments(
        routeNodes: data.routeNodes,
        pathParameters: data.pathParameters,
      ),
      hiddenQueryParameters: _hiddenQueryParameters(
        routeNodes: data.routeNodes,
        queryParameters: data.queryParameters,
      ),
    );
  }

  Iterable<PathRouteNode> _visiblePathRouteNodes(
    Iterable<RouteNode> routeNodes,
  ) sync* {
    PathRouteNode? hiddenAncestor;

    for (final node in routeNodes) {
      if (node is! PathRouteNode) {
        continue;
      }

      if (hiddenAncestor case final ancestor?
          when !ancestor.containsNode(node)) {
        hiddenAncestor = null;
      }

      final inheritedHidden = hiddenAncestor != null;
      final hidesOwnSubtree = node.pathVisibility == UriVisibility.hidden;
      if (!inheritedHidden && hidesOwnSubtree) {
        hiddenAncestor = node;
      }
      if (!inheritedHidden && !hidesOwnSubtree) {
        yield node;
      }
    }
  }

  IList<String> _hiddenPathSegments({
    required IList<RouteNode> routeNodes,
    required IMap<UnboundPathParam<dynamic>, String> pathParameters,
  }) {
    final allSegments = _buildPathSegments(
      routeNodes.pathRouteNodes,
      pathParameters,
    );
    final visibleSegments = _buildPathSegments(
      _visiblePathRouteNodes(routeNodes),
      pathParameters,
    );
    if (visibleSegments.length >= allSegments.length) {
      return const IListConst([]);
    }
    return allSegments.skip(visibleSegments.length).toIList();
  }

  IList<String> _buildPathSegments(
    Iterable<PathRouteNode> routeNodes,
    IMap<UnboundPathParam<dynamic>, String> pathParameters,
  ) {
    final uriPathSegments = <String>[];
    for (final routeNode in routeNodes) {
      for (final pathSegment in routeNode.path) {
        switch (pathSegment) {
          case LiteralPathSegment():
            uriPathSegments.add(pathSegment.value);
          case PathParam():
            final rawValue = pathParameters[pathSegment.unboundParam];
            if (rawValue == null) {
              throw StateError(
                'Missing value for path parameter `$pathSegment` on '
                '${routeNode.runtimeType}.',
              );
            }
            uriPathSegments.add(rawValue);
        }
      }
    }

    return uriPathSegments.toIList();
  }

  IMap<String, String> _visibleQueryParameters({
    required Iterable<RouteNode> routeNodes,
    required IMap<String, String> queryParameters,
  }) {
    final hiddenNames = _hiddenQueryParameterNames(routeNodes);
    if (hiddenNames.isEmpty) {
      return queryParameters;
    }
    return queryParameters.keepKeys(
      queryParameters.keys.toSet().difference(hiddenNames),
    );
  }

  IMap<String, String> _hiddenQueryParameters({
    required Iterable<RouteNode> routeNodes,
    required IMap<String, String> queryParameters,
  }) {
    final hiddenNames = _hiddenQueryParameterNames(routeNodes);
    if (hiddenNames.isEmpty) {
      return const IMapConst({});
    }
    return queryParameters.keepKeys(hiddenNames);
  }

  Set<String> _hiddenQueryParameterNames(Iterable<RouteNode> routeNodes) {
    final hiddenNames = <String>{};
    final hiddenNamesInheritedByKey = <String>{};

    for (final node in routeNodes) {
      if (node is! PathRouteNode) {
        continue;
      }

      for (final queryParameter in node.queryParameters) {
        if (queryParameter.uriVisibility == UriVisibility.hidden) {
          hiddenNames.add(queryParameter.name);
          hiddenNamesInheritedByKey.add(queryParameter.name);
          continue;
        }

        if (hiddenNamesInheritedByKey.contains(queryParameter.name)) {
          hiddenNames.add(queryParameter.name);
        }
      }
    }

    return hiddenNames;
  }

  IList<RouteNode> _trimNodesToLastMatchingLocation(
    WorkingRouterData data,
    AnyLocation lastRemainingLocation,
  ) {
    final lastRemainingNodeIndex = data.routeNodes.indexWhere(
      (node) => identical(node, lastRemainingLocation),
    );
    return data.routeNodes.take(lastRemainingNodeIndex + 1).toIList();
  }

  IList<RouteNode> _trimTrailingScopes(IList<RouteNode> routeNodes) {
    var end = routeNodes.length;
    while (end > 0 && routeNodes[end - 1] is Scope) {
      end -= 1;
    }
    return routeNodes.take(end).toIList();
  }

  WorkingRouterData? _dataConstrainedToNavigator(
    WorkingRouterData data, {
    required AnyRouteNodeId locationId,
  }) {
    final deepestLocation = _rootDelegate.deepestLocationInNavigator(
      data: data,
      locationId: locationId,
    );
    if (deepestLocation == null) {
      return null;
    }
    if (identical(deepestLocation, data.leaf)) {
      return data;
    }

    final routeNodes = _trimNodesToLastMatchingLocation(data, deepestLocation);
    final pathRouteNodes = routeNodes.pathRouteNodes;
    return _buildData(
      routeNodes: routeNodes,
      pathParameters: data.pathParameters.keepKeys({
        for (final element in pathRouteNodes)
          ...element.path.whereType<PathParam<dynamic>>().map(
            (it) => it.unboundParam,
          ),
      }),
      queryParameters: data.queryParameters.keepKeys(
        pathRouteNodes
            .expand((element) => element.queryParameters.map((it) => it.name))
            .toSet(),
      ),
    );
  }

  Map<UnboundPathParam<dynamic>, String> _resolvePathParameterWrites({
    required Iterable<PathRouteNode> nodes,
    required WritePathParameters? writePathParameters,
  }) {
    if (writePathParameters == null) {
      return const {};
    }

    final resolved = <UnboundPathParam<dynamic>, String>{};
    writePathParameters(
      nodes,
      <T>(PathRouteNode node, PathParam<T> parameter, T value) {
        final isDeclared = node.path.any(
          (segment) {
            if (segment is! PathParam<dynamic>) {
              return false;
            }
            return identical(segment.unboundParam, parameter.unboundParam);
          },
        );
        if (!isDeclared) {
          throw StateError(
            'The path parameter `$parameter` is not declared by '
            '${node.runtimeType}.',
          );
        }
        resolved[parameter.unboundParam] = parameter.codec.encode(value);
      },
    );
    return resolved;
  }

  IMap<String, String> _mergeQueryParameterWrites({
    required IMap<String, String>? initialQueryParameters,
    required Iterable<PathRouteNode> nodes,
    required WriteQueryParameters? writeQueryParameters,
  }) {
    final currentQueryParameters =
        initialQueryParameters ?? IMap<String, String>();
    final resolved = _resolveQueryParameterWrites(
      nodes,
      writeQueryParameters,
    );
    final withoutDefaultValueWrites = resolved.defaultValueKeys.isEmpty
        ? currentQueryParameters
        : currentQueryParameters.keepKeys(
            currentQueryParameters.keys.toSet().difference(
              resolved.defaultValueKeys,
            ),
          );
    return withoutDefaultValueWrites.addAll(resolved.values.toIMap());
  }

  ({Map<String, String> values, Set<String> defaultValueKeys})
  _resolveQueryParameterWrites(
    Iterable<PathRouteNode> locations,
    WriteQueryParameters? writeQueryParameters,
  ) {
    if (writeQueryParameters == null) {
      return (values: const {}, defaultValueKeys: const <String>{});
    }

    final values = <String, String>{};
    final defaultValueKeys = <String>{};
    writeQueryParameters(
      locations,
      <T>(PathRouteNode node, QueryParam<T> parameter, T value) {
        final isDeclared = node.queryParameters.any(
          (declaredParameter) => identical(
            declaredParameter.unboundParam,
            parameter.unboundParam,
          ),
        );
        if (!isDeclared) {
          throw StateError(
            'The query parameter `$parameter` is not declared by '
            '${node.runtimeType}.',
          );
        }

        if (parameter case final DefaultQueryParam<T> defaultParameter) {
          if (defaultParameter.defaultValue == value) {
            values.remove(parameter.name);
            defaultValueKeys.add(parameter.name);
            return;
          }
        }

        defaultValueKeys.remove(parameter.name);
        values[parameter.name] = parameter.codec.encode(value);
      },
    );
    return (values: values, defaultValueKeys: defaultValueKeys);
  }

  /// Notifies all location observers after a route change.
  void _notifyObserversAfterRouteChange({
    required IList<AnyLocation>? oldLocations,
    required IList<AnyLocation> newLocations,
  }) {
    if (oldLocations?.isEmpty ?? true) {
      return;
    }

    final observers = _observers.values.toList(growable: false).reversed;

    // Get observers in reverse order so that the last added one
    // (i.e., the innermost LocationObserver) is called first.
    for (final registration in observers) {
      final observer = registration.state;
      if (!observer.mounted) {
        continue;
      }
      final observedLocation = registration.location;
      if (oldLocations!.contains(observedLocation)) {
        if (newLocations.contains(observedLocation)) {
          observer.widget.afterUpdate?.call();
        }
      } else {
        if (newLocations.contains(observedLocation)) {
          observer.widget.afterEnter?.call();
        }
      }
    }
  }

  void _updateData(WorkingRouterData data) {
    // ignore: deprecated_member_use_from_same_package
    _data = data;
    _rootDelegate.updateData(data);
    notifyListeners();
  }

  /// Logs a committed [transition].
  ///
  /// [from] is the data the router left. Unlike [RouteTransition.from], it is
  /// kept for unmatched routes, so the log still shows their URI.
  void _logTransition(
    RouteTransition transition, {
    required WorkingRouterData? from,
  }) {
    final RouteTransition(:to, :trigger, :policy, :redirects) = transition;
    final redirectChain = redirects.isEmpty
        ? '<none>'
        : redirects.map((it) => '${it.from.uri} -> ${it.to.uri}').join(', ');
    logger.info(
      'transition ${trigger.name}: ${from?.uri ?? '<none>'} -> ${to.uri}\n'
      '  policy: ${policy.name}\n'
      '  redirects: $redirectChain\n'
      '  leaf: ${_debugNodeName(to.leaf)}\n'
      '  path template: ${_debugPathTemplate(to)}\n'
      '  route chain: ${_debugRouteChain(to)}\n'
      '  query parameters: ${_debugQueryParameters(to)}',
    );
  }

  String _debugPathTemplate(WorkingRouterData data) {
    if (data.routeNodes.isEmpty) {
      return '<unmatched>';
    }
    return data.routeNodes.pathRouteNodes.buildPathTemplate();
  }

  String _debugRouteChain(WorkingRouterData data) {
    if (data.routeNodesWithOverlays.isEmpty) {
      return '<empty>';
    }
    return data.routeNodesWithOverlays.map(_debugNodeName).join(' > ');
  }

  String _debugNodeName(RouteNode? node) {
    if (node == null) {
      return '<none>';
    }
    return node.runtimeType.toString();
  }

  String _debugQueryParameters(WorkingRouterData data) {
    if (data.queryParameters.isEmpty) {
      return '{}';
    }
    final entries = data.queryParameters.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return '{${entries.map((it) => '${it.key}: ${it.value}').join(', ')}}';
  }

  void addNestedDelegate(WorkingRouterDelegate delegate) {
    _nestedDelegates.add(delegate);
  }

  void removeNestedDelegate(WorkingRouterDelegate delegate) {
    _nestedDelegates.remove(delegate);
  }
}

bool _overlayConditionsMatch(
  List<OverlayCondition<dynamic>> conditions,
  IMap<String, String> queryParameters,
) {
  for (final condition in conditions) {
    final rawValue = queryParameters[condition.parameter.name];
    final value = rawValue == null
        ? condition.parameter.defaultValue
        : condition.parameter.codec.decode(rawValue);
    if (value != condition.value) {
      return false;
    }
  }
  return true;
}

class NestedWorkingRouterSailor extends ChangeNotifier
    implements WorkingRouterDataSailor {
  final WorkingRouter router;
  WorkingRouterKey routerKey;

  NestedWorkingRouterSailor({
    required this.router,
    required this.routerKey,
  }) {
    router.addListener(notifyListeners);
  }

  @override
  WorkingRouterData get data => router.data;

  @override
  RouteTarget get routeTarget => router.routeTarget;

  @override
  void routeTo(RouteTarget target) {
    router.routeTo(target);
  }

  @override
  void routeToStatic(
    Uri uri, {
    IList<String> hiddenPathSegments = const IListConst([]),
    IMap<String, String> hiddenQueryParameters = const IMapConst({}),
  }) {
    router.routeToStatic(
      uri,
      hiddenPathSegments: hiddenPathSegments,
      hiddenQueryParameters: hiddenQueryParameters,
    );
  }

  @override
  void routeToId(
    AnyRouteNodeId id, {
    WritePathParameters? writePathParameters,
    WriteQueryParameters? writeQueryParameters,
  }) {
    router.routeToId(
      id,
      writePathParameters: writePathParameters,
      writeQueryParameters: writeQueryParameters,
    );
  }

  @override
  void routeToChildWhere(
    bool Function(AnyLocation location) predicate, {
    WritePathParameters? writePathParameters,
    WriteQueryParameters? writeQueryParameters,
  }) {
    router.routeToChildWhere(
      predicate,
      writePathParameters: writePathParameters,
      writeQueryParameters: writeQueryParameters,
    );
  }

  @override
  void routeToChild<T>({
    WritePathParameters? writePathParameters,
    WriteQueryParameters? writeQueryParameters,
  }) {
    router.routeToChild<T>(
      writePathParameters: writePathParameters,
      writeQueryParameters: writeQueryParameters,
    );
  }

  @override
  void routeBack() {
    router.routeBackInNavigator(routerKey);
  }

  @override
  void routeBackFrom(AnyLocation fromLocation) {
    router.routeBackFrom(fromLocation);
  }

  @override
  void routeBackUntil(bool Function(AnyLocation location) match) {
    router.routeBackUntil(match);
  }

  @override
  void dispose() {
    router.removeListener(notifyListeners);
    super.dispose();
  }
}

/// A synchronous callback that resolves how to handle a route transition.
///
/// Keep this callback fast and side-effect free. It runs for every candidate of
/// an attempt, including attempts that are later blocked, declined by a leave
/// guard, or superseded. Use [TransitionCompletedCallback] to react to
/// attempts that went through.
///
/// It must not start a navigation: calling [WorkingRouter.routeTo], another
/// route method, or [WorkingRouter.refresh] while it runs fails an assertion.
/// Reading state in it may synchronously notify listeners that call
/// [WorkingRouter.revalidate]; that revalidation is deferred until the
/// resolving attempt has settled.
typedef TransitionResolver =
    TransitionDecision Function(
      WorkingRouter router,
      TransitionRequest request,
    );

/// Called once for every navigation attempt that went through.
///
/// An attempt goes through when it commits, or when it resolves to the
/// current route data without a commit; [RouteTransition.changed] tells the
/// two apart. Attempts that the resolver blocks, that a
/// [LocationObserver.canLeave] declines, or that a newer attempt supersedes
/// are not reported.
///
/// For a commit, the callback runs after the router has updated its data and
/// notified its listeners, and after the [LocationObserver.afterLeave]
/// callbacks of removed locations have started. [LocationObserver.afterEnter]
/// and [LocationObserver.afterUpdate] run later, after the next frame. Errors
/// are reported through [FlutterError.reportError] and do not affect the
/// attempt.
typedef TransitionCompletedCallback =
    void Function(WorkingRouter router, RouteTransition transition);

final class _LocationObserverRegistration {
  final LocationObserverState state;
  final AnyLocation location;

  const _LocationObserverRegistration({
    required this.state,
    required this.location,
  });
}

final class _LocationObserverSnapshot {
  final Future<bool> Function()? canLeave;
  // ignore: avoid_futureor_void
  final FutureOr<void> Function(RouteTransition transition)? afterLeave;

  const _LocationObserverSnapshot({
    required this.canLeave,
    required this.afterLeave,
  });
}
