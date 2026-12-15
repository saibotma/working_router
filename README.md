# working_router

A Flutter router built around a typed route tree and a DSL-style route
definition API.

## Core Ideas

- `Location<Self>` is the main typed semantic route node API.
- `Location<Self>` is override-based: route-node configuration lives in the
  node class' `build(...)` method.
- `Shell` is a directly constructible structural route node that inserts a nested navigator.
- `MultiShell` is the parallel-shell variant for layouts with multiple sibling nested navigators.
- Routes are defined in `build(...)` with ordered builder calls:
  - `pathLiteral(...)`
  - `pathParam(...)`
  - `queryParam(...)`
- The same `build(...)` method also configures location content, optional page
  wrappers, and child `RouteNode`s.
- `@RouteNodes()` generates typed `routeToX(...)` helpers and `XRouteTarget`
  classes, plus start-anchored `childXTarget(...)` helpers, from one canonical
  route-tree file.

## Recommended Setup

The generator works best when you keep one canonical route-tree file and let
everything else import it.

1. Create a dedicated route-tree file such as
   [`example/lib/route_nodes.dart`](example/lib/route_nodes.dart).
2. Put `part 'route_nodes.g.dart';` in that file.
3. Annotate the canonical `buildRouteNodes(...)` entrypoint with `@RouteNodes()`.
4. Return the root nodes from that function.
5. Build the router with `buildRouteNodes: (rootRouterKey) => buildRouteNodes(rootRouterKey: rootRouterKey, ...)`.

See:
- [`example/lib/route_nodes.dart`](example/lib/route_nodes.dart)
- [`example/lib/main.dart`](example/lib/main.dart)

## Defining Nodes

The route API is centered around lightweight route-node classes. Subclass
`Location<Self>` and put the node's path, params, content, page, and child
configuration inside `build(...)`.

```dart
final detailId = RouteNodeId<DetailRouteNode>();

class ExampleRouteNode extends Location<ExampleRouteNode> {
  ExampleRouteNode({
    super.id,
  });

  @override
  void build(LocationBuilder builder) {
    builder.pathLiteral('items');
    final itemId = builder.stringPathParam();
    final filter = builder.defaultStringQueryParam(
      'filter',
      defaultValue: 'all',
    );

    builder.content = Content.builder((context, data) {
      return Text(
        '${data.param(itemId)}:${data.param(filter)}',
      );
    });

    builder.children = [
      DetailRouteNode(id: detailId),
    ];
  }
}

class DetailRouteNode extends Location<DetailRouteNode> {
  DetailRouteNode({super.id});

  @override
  void build(LocationBuilder builder) {
    builder.pathLiteral('detail');
    builder.content = Content.widget(const DetailScreen());
  }
}

final exampleId = RouteNodeId<ExampleRouteNode>();

final example = ExampleRouteNode(
  id: exampleId,
);
```

Important details:

- Path order is defined by call order inside `build(...)`.
- Query parameter names are explicit strings on `queryParam(...)`.
- Each location should declare the path and query parameters it reads. Do not
  hide parameter declarations behind fallback expressions like
  `existingParam ?? builder.stringQueryParam('filter')`; generated helpers
  require builder route declarations to be direct statements or local
  initializers in `build(...)`.
- The builder also exposes typed shortcuts like `stringPathParam()`,
  `intQueryParam('page')`, `defaultIntQueryParam('page',
  defaultValue: 1)`,
  `uriPathParam()`, `uriQueryParam('next')`,
  `enumPathParam(MyEnum.values)`, and
  `defaultEnumQueryParam('filter', MyEnum.values,
  defaultValue: MyEnum.all)`.
- Required query parameters are represented as `RequiredQueryParam<T>`.
  Default-bearing query parameters are represented as `DefaultQueryParam<T>`;
  use `defaultQueryParam(...)` or a typed `default...QueryParam(...)` shortcut
  when a query param has a default.
  Reusable defaults can be declared with `DefaultUnboundQueryParam<T>` and
  bound with `builder.bindDefaultQueryParam(...)`.
- Generated route helpers wrap query-parameter arguments so the target can
  distinguish value writes from inherited and absent query state. Pass required
  query parameters with `.value(value)`. Default-bearing query parameters can
  be omitted to inherit the current value, passed as `.value(value)`, or passed
  as `.absent` to remove the query entry from the target route state.
- For nullable query params with a default `null`, use the nullable shortcuts
  like `nullableStringQueryParam('filter')`,
  `nullableBoolQueryParam('enabled')`, or
  `nullableDateTimeQueryParam('endDateTime')`.
  Those nullable shortcuts always default to `null` and do not accept a custom
  default value.
- Path parameters are intentionally non-nullable. They represent matched URI
  segments, so a missing value means the route does not match rather than
  producing `null`. Use query parameters for optional values.
- Child routes are assigned with `builder.children = [...]`.
- Concrete route node subclasses should use the `RouteNode` suffix, for example
  `AccountRouteNode`. This keeps colocated route declarations distinct from
  screens, Flutter `Route`s, and other feature-local node types.
- Route node classes often fit well next to the screen or feature they render.
  When possible, name the route node after that screen with `RouteNode` in place
  of the `Screen` suffix, such as `AccountRouteNode` next to `AccountScreen`.
- Put node ids next to the composition site that assigns them. Prefer concise
  names like `chatChannelFinalizeAddMembersId` when the route name is already
  specific enough, and add `RouteNodeId` / `LocalRouteNodeId` only when the
  shorter name would be confused with a domain id, such as `accountRouteNodeId`
  instead of `accountId`. If `ParentRouteNode` creates
  `ChildRouteNode(id: childId)`, keep `childId` in the parent/composition file.
  Root ids usually live in the canonical route-tree file that returns the root
  node.
- When descendants need handles declared by the parent, such as params, shell
  router keys, or multi-shell slots, accept
  `ChildrenBuilder<Self> buildChildren` and call it after those handles have
  been assigned.
- Page keys can be configured with `builder.pageKey = ...`, using
  `PageKey.templatePath()`, `PageKey.path()`, or `PageKey.custom(...)`.
- `builder.content = Content.widget(...)` is the constant-widget variant.
- `builder.content = Content.builder(...)` is the data-aware variant.
- `builder.content = const Content.none()` creates a semantic non-rendering
  location that can still be terminal.
- Leaving `content` unset is equivalent to `Content.none()`.
- `builder.page = ...` only overrides the default page wrapper around rendered
  content.
- For rare cross-cutting cases, define reusable unbound params with
  `UnboundPathParam` / `UnboundQueryParam`, bind them with
  `builder.bindParam(...)`, read the bound `Param` with `param.read(data)` or
  `data.param(param)`, and read reusable unbound definitions with
  `param.readOrNull(data)` or `data.paramOrNull(param)`.
- Query values should be read through `data.param(...)` or
  `data.paramOrNull(...)`, not by indexing the raw query parameter map. The
  typed helpers enforce active-route membership and apply codecs/defaults.
- `WorkingRouterData` exposes the full matched chain as `data.routeNodes`.
  Use `data.lastMatched<T>()` when you need the most specific matched node of a
  type, use `data.lastMatchedWithId(someNodeId)` when you want that lookup to
  also return the node as a concrete type from a typed id token, and use
  `data.leaf` / `data.leafWithId(someNodeId)` when you specifically need the
  terminal semantic location.
- `content` and `defaultContent` may depend on `context` and `data`, but they
  should not switch semantic page role based on other external mutable state.

Reusable unbound params are mainly useful when outer code needs nullable access
to a route param without owning the location that declares it:

```dart
final accountId = UnboundPathParam<AccountId>(const AccountIdCodec());

class AccountRouteNode extends Location<AccountRouteNode> {
  final ChildrenBuilder<AccountRouteNode>? buildChildren;
  late final Param<AccountId> boundAccountId;

  AccountRouteNode({this.buildChildren});

  @override
  void build(LocationBuilder builder) {
    builder.pathLiteral('accounts');
    boundAccountId = builder.bindParam(accountId);
    builder.children = buildChildren?.call(this) ?? const [];
  }
}

final account = AccountRouteNode(
  buildChildren: (account) => [
    DashboardRouteNode(accountId: account.boundAccountId),
  ],
);

// Somewhere outer in the widget tree:
final activeAccountId = accountId.readOrNull(data);
```

If a route node itself should keep access to a bound param after `build(...)`,
store the returned `Param<T>` on the node instance:

```dart
class AccountRouteNode extends Location<AccountRouteNode> {
  late final Param<AccountId> accountId;

  @override
  void build(ShellBuilder builder) {
    accountId = builder.pathParam(const AccountIdCodec());
    builder.children = [
      DashboardRouteNode(id: RouteId.dashboard, accountId: accountId),
    ];
  }
}
```

This is useful when matched node instances should expose their bound params for
safe reads later:

```dart
final activeAccountId = account.accountId.read(data);
```

The generator supports this assignment pattern when producing typed route
helpers.

See:
- [`example/lib/route_nodes.dart`](example/lib/route_nodes.dart)
- [`example/lib/splash_screen.dart`](example/lib/splash_screen.dart)
- [`example/lib/alphabet_sidebar_screen.dart`](example/lib/alphabet_sidebar_screen.dart)

## Scope Vs Shell Vs ShellLocation

Use a `Scope<Self>` when you want a shared route scope without rendering
anything inline. A scope:
- can define shared path and query parameters
- can hold child locations
- does not build a page
- does not create a nested navigator

Typical use case:
- multiple legal pages share the same `languageCode` query parameter
- a subtree shares a path prefix but has no shared UI wrapper

Use a `Shell` when the subtree needs its own visible wrapper and nested
navigator boundary. A shell:
- can define shared path and query parameters
- can hold child locations
- does build a wrapper widget/page
- does create a nested navigator for its child subtree
- may define `defaultContent` / `defaultPage` for that implicit nested slot

If no later matched descendant is actually assigned to the shell's
`routerKey`, the shell does not contribute a page for that match and behaves
like a `Scope` instead. This lets you keep a shell in the tree for shared
path/query scope while routing descendants to an ancestor navigator on smaller
layouts. When `defaultContent` is configured, that default page becomes the
root page of the shell navigator and keeps the shell renderable even if the
matched descendants are all routed elsewhere.

You can also disable the shell navigator explicitly with
`navigatorEnabled: false`. In that mode the shell stays in the tree for
path/query structure, but descendants inherit the shell parent navigator
automatically. Explicit `parentRouterKey: routerKey` references are also
aliased back to that parent navigator, so responsive shells do not require
rewriting every child.

Typical use case:
- a sidebar or tab layout that stays visible while child routes change
- an account area like `/accounts/:id/...` where children render inside a
  common scaffold

Use a `ShellLocation` when that nested navigator boundary belongs to exactly
one semantic location instead of a shell plus one child location. A shell
location:
- has an `id` like a normal location
- defines its own path, query params, widget, and page
- also defines an outer shell wrapper/page on the parent navigator
- creates a nested navigator for its child subtree
- may define `defaultContent` / `defaultPage` for that implicit nested slot
- can disable that nested navigator with `navigatorEnabled: false`

Typical use case:
- a `/settings` route that opens in a modal shell and then renders nested
  `/settings/theme-mode` pages inside that modal
- a flow root that needs both a semantic location id and an outer container
  page without introducing an extra `Shell -> Location` nesting level

Use a `MultiShell` when one wrapper needs multiple sibling nested navigators,
such as a split view with independent left and right stacks. Use a
`MultiShellLocation` when that split shell is also a semantic location with an
`id` and an inner location page. Extra multi-shell slots may define default
content and page wrappers. If an enabled slot has neither routed content nor
default content, the router throws instead of silently leaving that pane
empty. A slot's default page stays in the same navigator and acts as that
slot's root page beneath deeper routed pages.

## Composing Children

Prefer self-contained feature nodes. Put the route node next to the screen it
draws and, when possible, name it like the screen with `RouteNode` instead of
`Screen`, such as `AccountRouteNode` next to `AccountScreen`. Let that node
declare its own route configuration and children in `build(...)`.

```dart
class AccountRouteNode extends Location<AccountRouteNode> {
  AccountRouteNode({super.id});

  @override
  void build(LocationBuilder builder) {
    builder.pathLiteral('account');
    builder.content = Content.widget(const AccountScreen());
    builder.children = [
      AccountOverviewRouteNode(),
      AccountSettingsRouteNode(),
    ];
  }
}
```

Use the container node style only when the node intentionally represents a
reusable container whose contents are supplied by its caller. In that case the
node owns an explicit constructor field and assigns it inside `build(...)`:

```dart
class LegalRouteNode extends Scope<LegalRouteNode> {
  final List<RouteNode> children;

  LegalRouteNode({this.children = const []});

  @override
  void build(ScopeBuilder builder) {
    builder.children = children;
  }
}

final legal = LegalRouteNode(
  children: [
    PrivacyRouteNode(id: RouteId.privacy),
    TermsRouteNode(id: RouteId.terms),
  ],
);
```

Use `ChildrenBuilder<Self>` when children need handles that the parent
declares during `build(...)`. Assign the handle to a `late final` field before
calling the child factory:

```dart
class ChatSplitRouteNode extends AbstractMultiShell {
  late final MultiShellSlot listSlot;
  late final MultiShellSlot detailSlot;
  final ChildrenBuilder<ChatSplitRouteNode>? buildChildren;

  ChatSplitRouteNode({this.buildChildren});

  @override
  void build(MultiShellBuilder builder) {
    listSlot = builder.slot(
      defaultContent: DefaultContent.widget(const ChannelListScreen()),
    );
    detailSlot = builder.slot();
    builder.content = MultiShellContent.builder(
      (context, data, slots) => Row(
        children: [
          Expanded(child: slots.child(listSlot)),
          Expanded(child: slots.child(detailSlot)),
        ],
      ),
    );
    builder.children = buildChildren?.call(this) ?? const [];
  }
}

final chat = ChatSplitRouteNode(
  buildChildren: (chat) => [
    SearchRouteNode(parentRouterKey: chat.listSlot.routerKey),
    ChannelDetailRouteNode(
      id: RouteId.detail,
      parentRouterKey: chat.detailSlot.routerKey,
    ),
  ],
);
```

`Shell` and `MultiShell` are still directly constructible structural nodes for
inline navigator boundaries:

```dart
Shell(
  build: (builder, shell, routerKey) {
    builder.content = ShellContent.builder(
      (context, data, child) => Scaffold(body: child),
    );
    builder.defaultContent = DefaultContent.widget(const Placeholder());
    builder.children = [
      DashboardRouteNode(id: RouteId.dashboard),
    ];
  },
);
```

## Page Keys

By default, pages use `PageKey.templatePath()`.

```dart
builder.pageKey = const PageKey.templatePath();
```

This keys a page by its route template, not by hydrated path values. That
means `/lesson/1` and `/lesson/2` reuse the same page identity, while
`/lesson/1/edit` becomes a different page. This is usually the right default
when changing a path parameter should update the existing page instead of
replacing it.

In practice, that means:
- a detail screen can switch from item `1` to item `2` without replacing the
  page
- page-level state tied to that page key stays alive
- nested widgets can still react to the new path parameter and rebuild
- navigating to `/lesson/1/edit` still creates a different page

If the hydrated path value should produce a different page identity, use
`PageKey.path()` instead:

```dart
builder.pageKey = const PageKey.path();
```

This keys by the matched path, so `/lesson/1` and `/lesson/2` become different
pages. Use it when route parameter changes should reset page-level state or
animate like a page replacement.

In practice, that means:
- going from `/lesson/1` to `/lesson/2` behaves like a new page
- page-level state is reset because the page key changes
- page transitions can animate like a replacement instead of an in-place update

Example:

```dart
class LessonRouteNode extends Location<LessonRouteNode> {
  LessonRouteNode({super.id});

  @override
  void build(LocationBuilder builder) {
    final lessonId = builder.stringPathParam();
    builder.content = Content.builder((context, data) {
      return LessonScreen(lessonId: lessonId.read(data));
    });
    builder.pageKey = const PageKey.templatePath();
  }
}
```

Use `PageKey.templatePath()` if changing `lessonId` should keep the same page.
Use `PageKey.path()` if changing `lessonId` should replace that page.

For everything else, use `PageKey.custom(...)`.

## Defining Shells

`Shell` stays directly constructible:

```dart
Shell(
  navigatorEnabled: screenSize != ScreenSize.small,
  build: (builder, shell, routerKey) {
    builder.content = ShellContent.builder((context, data, child) {
      return Scaffold(body: child);
    });

    builder.children = [SomeRouteNode(id: MyRouteId.some)];
  },
)
```

Shells create their own nested navigator keys internally. When
`navigatorEnabled` is false, the builder still receives that stable shell key,
but routing ownership aliases it back to the shell parent navigator. That
means children can either inherit implicitly or keep using
`parentRouterKey: routerKey` without forcing a second responsive tree.

Nested shell routing is hosted by a stateful internal widget, so the nested
delegate keeps its own navigator key and stack across
`WorkingRouter.refresh()` as long as that shell widget is reused. That is what
makes dynamic route-tree refreshes practical here, because nested navigator
state can survive tree changes that still keep the same shell alive.

`WorkingRouter.refresh()` stages a rebuilt route-node tree, rematches the full
current route configuration against it, and revalidates that candidate as a
mandatory transition. The tree and resolved route are committed together once
the transition resolver allows or redirects the candidate. Leave guards are not
consulted, and a resolver that blocks a refresh throws `StateError`, as
[Transition Callbacks](#transition-callbacks) describes. A refresh superseded by
a newer route attempt keeps the previously committed tree and route.

Refreshes driven by layout, such as a screen size change, must not remove
locations that hold state, such as an editor with unsaved changes. Keep the
type, `id`, and `localId` of such locations stable across layouts. The rebuilt
tree then still contains the current location, so the refresh does not leave
it and runs no leave callbacks.

After a successful refresh, `RouteNode` objects from the old tree are no longer
live. If a widget needs to route via a child target, it is safe to pass the
route node from the current build/default-content callback to child widgets as
a constructor argument. Do not keep route-node instances in widget state,
controllers, providers, or memoized callbacks across refreshes. If a current
build/default-content callback still receives an old route-node instance after
refresh, that is likely a working_router bug.

This is shown in the package example in
[`example/lib/route_nodes.dart`](example/lib/route_nodes.dart).

## Defining Shell Locations

`ShellLocation<Self>` is the shorthand for the common
`Shell + one child Location`
shape:

```dart
class SettingsRouteNode extends ShellLocation<SettingsRouteNode> {
  final ScreenSize screenSize;
  final List<RouteNode> children;

  SettingsRouteNode({
    super.id,
    required this.screenSize,
    this.children = const [],
  }) : super(navigatorEnabled: screenSize != ScreenSize.small);

  @override
  void build(ShellLocationBuilder builder) {
    builder.pathLiteral('settings');

    builder.shellContent = ShellContent.builder((context, data, child) {
      return Dialog(child: child);
    });

    builder.defaultContent = DefaultContent.widget(const Placeholder());
    builder.content = Content.widget(const SettingsScreen());
    builder.page = (key, child) {
      return MaterialPage(key: key, child: child);
    };

    builder.children = children;
  }
}

final settings = SettingsRouteNode(
  id: RouteId.settings,
  screenSize: screenSize,
  children: [
    ThemeModeRouteNode(id: RouteId.themeMode),
  ],
);
```

Use:
- `content = ...` and `page = ...` for the inner location page rendered inside
  the nested navigator
- `defaultContent = ...` and `defaultPage = ...` for the implicit nested slot
  root page, especially when `content = const Content.none()`
- `shellContent = ...` and `shellPage = ...` for the outer shell wrapper
  rendered on the parent navigator
- `navigatorEnabled: false` when the shell location should collapse down to a
  normal location on smaller layouts while keeping the same tree shape

## Defining Multi Shell Locations

`MultiShellLocation<Self>` is the parallel-shell variant for layouts with
multiple sibling slot navigators plus one built-in `contentSlot` for the
location's own page, such as a desktop split view with independent left and
right stacks.

```dart
class ChatRouteNode extends MultiShellLocation<ChatRouteNode> {
  late final MultiShellSlot listSlot;
  final ScreenSize screenSize;
  final ChildrenBuilder<ChatRouteNode>? buildChildren;

  ChatRouteNode({
    super.id,
    required this.screenSize,
    this.buildChildren,
  }) : super(navigatorEnabled: screenSize != ScreenSize.small);

  @override
  void build(MultiShellLocationBuilder builder) {
    builder.pathLiteral('chat');

    listSlot = builder.slot(
      defaultContent: DefaultContent.widget(const ChannelListScreen()),
    );

    builder.shellContent = MultiShellContent.builder((
      context,
      data,
      slots,
    ) {
      return ChatScreen(
        leftChild: slots.child(listSlot),
        child: slots.child(contentSlot),
      );
    });

    builder.defaultContent = DefaultContent.widget(
      const EmptyDetailPlaceholder(),
    );
    builder.content = const Content.none();

    builder.children = buildChildren?.call(this) ?? const [];
  }
}

final chat = ChatRouteNode(
  id: RouteId.chat,
  screenSize: screenSize,
  buildChildren: (chat) => [
    ChannelListRouteNode(
      id: RouteId.channelList,
      parentRouterKey: chat.listSlot.routerKey,
    ),
    ChannelDetailRouteNode(
      id: RouteId.channelDetail,
      parentRouterKey: chat.contentSlot.routerKey,
    ),
  ],
);
```

Use:
- the `contentSlot` property for the location's own page navigator
- `defaultContent = ...` and `defaultPage = ...` for the implicit `contentSlot`
  root page
- `builder.slot()` for extra sibling navigators
- `slot.routerKey` to target any slot from child locations via `parentRouterKey`
- `slots.child(slot)` inside `shellContent` to place each active slot navigator
- `slots.childOrNull(slot)` when a disabled slot should simply be omitted from
  the layout
- `navigatorEnabled: false` to collapse the whole multi-shell back onto the
  parent navigator on smaller layouts while keeping the same route tree

## Hidden Paths

`builder.pathVisibility = RoutePathVisibility.hidden` hides a matched node's
path segments when the router generates its canonical URI. Descendants inherit
hidden visibility; the default value is `RoutePathVisibility.inherit`, and
there is no explicit visible override. Hidden paths are still accepted when they
are present in an incoming URL; after matching, the router omits them again from
`WorkingRouterData.uri`.

This keeps the current model simple and avoids storing hidden path state in
browser history or native route-information state. It does mean path visibility
is not a security boundary. Do not use hidden paths to protect routes or data;
use normal permission checks and route guards. If this behavior creates a
security or product issue later, the router can move to a typed route-state
model that distinguishes visible URL segments from hidden state during
matching.

## Browser History

`builder.browserHistory = RouteBrowserHistory.replace` keeps the browser URL in
sync without creating a new forward-routable history entry. When the active
route transition enters or leaves a `replace` node, working_router reports the
URI update as `RouteInformationReportingType.neglect`, so the browser replaces
the current history entry instead of pushing a new one.

The default is `RouteBrowserHistory.remember`, which uses normal browser
history behavior. Use `replace` for transient routed UI such as dialog-like
locations or panes that should be reflected in the URL but skipped by browser
back/forward history.

Redirects behave like server redirects: the redirected result never leaves the
URI it redirected away from as a browser history entry that only redirects
again. Which entry that is depends on what started the attempt:

- **Route information**, such as a typed URL, a deep link, or browser back and
  forward, already has a history entry for the URI the browser navigated to.
  When the transition resolver redirects it, the final route replaces that
  entry. This also holds when the redirect leads back to the current route.
- **Revalidation**, from `revalidate()` or `refresh()`, redirects away from the
  route of the current entry, such as a page whose permission was revoked. The
  final route replaces that entry, so browser back does not return to it.
- **Programmatic navigation**, such as `routeTo`, has no entry until it
  commits, so the routes it redirected away from never reach the history. Its
  final route adds an entry as usual.

Attempts without a redirect keep the normal behavior, and a `replace` node
still replaces the entry for any attempt that enters or leaves it.

## Query Filters

`builder.queryFilters = [...]` makes a normal route node match only when all
typed default query parameters have their configured values. Create each filter
from the typed query parameter with `someDefaultQueryParam.matches(value)` so
Dart checks that the filter value has the exact query parameter type. This is
useful for pane state such as a chat search view that should appear beside the
currently selected channel.

```dart
class ChatRouteNode extends MultiShellLocation<ChatRouteNode> {
  late final DefaultQueryParam<ChatDisplay> chatDisplay;
  late final MultiShellSlot listSlot;
  final ScreenSize screenSize;
  final ChildrenBuilder<ChatRouteNode>? buildChildren;

  ChatRouteNode({
    super.id,
    required this.screenSize,
    this.buildChildren,
  }) : super(navigatorEnabled: screenSize != ScreenSize.small);

  @override
  void build(MultiShellLocationBuilder builder) {
    builder.pathLiteral('chat');
    chatDisplay = builder.defaultEnumQueryParam(
      'chatDisplay',
      ChatDisplay.values,
      defaultValue: ChatDisplay.list,
    );

    listSlot = builder.slot(
      defaultContent: DefaultContent.widget(const ChannelListScreen()),
    );

    builder.shellContent = MultiShellContent.builder(
      (context, data, slots) => ChatScreen(
        leftChild: slots.child(listSlot),
        child: slots.child(contentSlot),
      ),
    );

    builder.children = buildChildren?.call(this) ?? const [];
  }
}

final chat = ChatRouteNode(
  id: RouteId.chat,
  screenSize: screenSize,
  buildChildren: (chat) => [
    SearchRouteNode(
      id: RouteId.search,
      chatDisplay: chat.chatDisplay,
      parentRouterKey: chat.listSlot.routerKey,
    ),
    ChannelDetailRouteNode(
      id: RouteId.channelDetail,
      parentRouterKey: chat.contentSlot.routerKey,
    ),
  ],
);
```

```dart
class SearchRouteNode extends Location<SearchRouteNode> {
  final DefaultQueryParam<ChatDisplay> chatDisplay;

  SearchRouteNode({
    required this.chatDisplay,
    super.parentRouterKey,
  });

  @override
  void build(LocationBuilder builder) {
    builder.queryFilters = [
      chatDisplay.matches(ChatDisplay.search),
    ];
    builder.content = Content.widget(const SearchScreen());
  }
}
```

With that tree, opening search while `/chat/channel/42` is selected routes to
`/chat/channel/42?chatDisplay=search`. Calling
`WorkingRouter.of(context).routeBack()` from inside the left nested navigator
resets `chatDisplay` to its default value without popping the channel detail.
This works because `WorkingRouter.of(context)` is navigator-aware inside
nested routing widgets: a `routeBack()` call removes the last active location
owned by that nested navigator. If that navigator has no active location left,
the router falls back to the parent/global back behavior.

## Transition Callbacks

`resolveTransition` is a synchronous, side-effect-free
`TransitionResolver`. It receives a `TransitionRequest` while a route attempt
is still speculative and can allow, block, or redirect matched and unmatched
targets. Redirected targets run through the resolver again with
`RouteTransitionTrigger.redirect`.

The resolver must not start a navigation itself. Calling `routeTo`, another
route method, or `refresh()` while it runs fails an assertion; return a
`RedirectTransition` instead.

A redirect can carry a `cause` that explains why the resolver redirected.
working_router never interprets it. The cause is not part of the route data or
the URI, it is not delivered to the target page, and it is lost on a reload.
The router only hands it back once the attempt has completed, so do not use it
to pass data to a page; put such data into the route target instead.

```dart
final router = WorkingRouter(
  buildRouteNodes: buildRouteNodes,
  noContentWidget: const SizedBox.shrink(),
  resolveTransition: (router, request) {
    if (mayOpen(request.to)) {
      return const AllowTransition();
    }
    return RedirectTransition.toUri(
      Uri(path: '/'),
      policy: request.trigger == RouteTransitionTrigger.revalidation
          ? RouteTransitionPolicy.mandatory
          : RouteTransitionPolicy.standard,
      cause: const RouteNotPermitted(),
    );
  },
  onTransitionCompleted: (router, transition) {
    final notPermitted = transition.redirects.any(
      (it) => it.cause is RouteNotPermitted,
    );
    if (notPermitted) {
      showNotPermittedNotice();
    }
  },
);
```

`onTransitionCompleted` runs once for every navigation attempt that went
through. It receives a `RouteTransition` that describes what happened:

- `trigger` is what started the attempt: `programmatic`, `revalidation`, or
  `routeInformation`. A redirect does not change it.
- `redirects` lists every redirect the resolver applied, in order, each with
  the candidate it redirected away from, the candidate it produced, and its
  `cause`. Redirects without a cause are included.
- `to` is the final destination and `policy` the final policy, including
  mandatory redirects.
- `changed` says whether the attempt committed new route state. It is false
  when the attempt resolved to the current route data. The attempt is still
  reported, for example when a link to a forbidden route is redirected back to
  the page the user is already on. A `refresh()` always commits its rebuilt
  route-node tree, so it reports `changed` as true even then.

`trigger` is what started an attempt, while `cause` is why a resolver
redirected it. The callback runs after a commit, including commits of
`revalidate()` and `refresh()`, and for attempts that resolve to the current
route. It does not run when the resolver blocks, a `canLeave` declines, or a
newer attempt supersedes the attempt. After a commit, it runs after the router
has notified its listeners and after the `afterLeave` callbacks of removed
locations have started. Failures are reported and do not affect navigation.

Call `router.revalidate()` after externally resolved state such as
authorization or required route data changes. Revalidation proposes the full
current configuration as an X-to-X transition, preserving hidden path and query
state. If it remains valid, the attempt is a no-op. If the resolver redirects
it with `RouteTransitionPolicy.mandatory`, the router must leave the current
route and does not consult its leave guards.

`revalidate()` works like marking something as needing a rebuild, so it is safe
to call from a listener of the state that the resolver reads. Reading that
state in the resolver can notify such a listener synchronously, while the
resolver runs. The router then defers the revalidation instead of interrupting
the resolving attempt, and runs it as soon as the resolver has returned: after
the attempt has committed, completed unchanged, or been blocked, or, when the
attempt waits for `canLeave` guards, while it waits. It then rechecks the route
that is still current, not the destination of the waiting attempt. Several
calls during one resolution run as one revalidation. A revalidation that keeps
the current route, or that the resolver blocks, does not supersede an attempt
that waits for a `canLeave` guard, such as an unsaved-changes confirmation.
Only a revalidation that redirects away from the current route supersedes it.
A redirect with `RouteTransitionPolicy.mandatory` then leaves the route without
waiting for the confirmation, so that a route that is no longer allowed does not
stay visible behind it. A redirect with `RouteTransitionPolicy.standard`
consults the `canLeave` guards again, and the route stays until they allow it.

`router.refresh()` also revalidates the current route, but against a rebuilt
route-node tree and always with `RouteTransitionPolicy.mandatory`. The rebuilt
tree reflects application state that has already changed, so a refresh cannot
be vetoed: leave guards of removed locations are not consulted, and their
`afterLeave` callbacks still run after the commit. The resolver sees
`RouteTransitionTrigger.revalidation` and `RouteTransitionPolicy.mandatory`. It
must allow the rematched route or redirect it, for example to `/`, because
returning `BlockTransition` throws `StateError`.

`LocationObserver.canLeave` handles ordinary leave permission, such as an
unsaved-changes confirmation. Keep it decision-only. Put cleanup in
`afterLeave`, which starts only after the final route has committed. It
receives the same `RouteTransition` as `onTransitionCompleted`:

```dart
LocationObserver(
  canLeave: () async => confirmDiscardChanges(),
  afterLeave: (transition) async {
    await draftController.release();
  },
  child: const EditorScreen(),
)
```

All leaving observers are processed innermost first. Asynchronous
`afterLeave` callbacks do not delay navigation or one another, and failures are
reported independently. They must capture required dependencies before their
observer unmounts.

Mandatory policy is sticky through redirect chains. Returning
`BlockTransition` after a mandatory redirect or during a refresh is a resolver
contradiction and throws `StateError`. A standard redirect remains guarded; this
is important when a valid guarded route attempts to open an invalid destination
and the resolver redirects somewhere else.

If the final resolved `WorkingRouterData` equals the current data, the attempt
is a no-op, unless it is a `refresh()`, which always commits its rebuilt tree: the resolver may have run, but guards, cleanup, listeners, and
observer update callbacks are skipped. `onTransitionCompleted` still runs, with
`RouteTransition.changed` set to false.

The resolver deliberately remains synchronous. This keeps transition
eligibility available ahead of time for future predictive-back integration;
asynchronous confirmation remains the responsibility of `canLeave`.

## Generated API

From `@RouteNodes()`, the generator emits:

- `routeToX(...)` helpers on `WorkingRouterSailor`
- `XRouteTarget(...)` classes for typed imperative navigation and redirects
- `childXTarget(...)` extension helpers on concrete location types for
  start-anchored child routing
- `routeToChildX(BuildContext context, ...)` extension helpers on concrete
  location types as sugar over `childXTarget(...)`
- `routeToFirstChildX(BuildContext context, ...)` only for ambiguous
  first-match child routing when no safe `childXTarget(...)` can be generated

For start-anchored child targets:

- global route ids are usually top-level `final someId = RouteNodeId<T>()`
  values, using `someRouteNodeId` when `someId` would be ambiguous
- child routing can use top-level `final someLocalId = LocalRouteNodeId<T>()`
  values via `localId`, using `someLocalRouteNodeId` when `someLocalId` would
  be ambiguous; local ids are preferred over route type names for generated
  `childXTarget(...)` names and matching
- both token types are intentionally non-const: ids are modeled as identity
  tokens, and repeated occurrences of the same route-node type may need
  distinct ids
- generated helper names derive from the referenced id variable name and strip
  common trailing suffixes like `RouteNodeId`, `LocalRouteNodeId`, `LocalId`,
  and `Id`
- when generated child helper names derive from a route-node type name, the
  generator strips common declaration suffixes like `RouteNode`, `Location`,
  `Overlay`, `Shell`, `Scope`, and `Node`
- if the same start node could reach multiple descendants that would generate the
  same `childXTarget(...)` helper, the generator suppresses that safe ancestor
  helper and generates `routeToFirstChildX(...)` instead

Runtime target types:

- `ChildRouteTarget(...)` is the safe form. It is anchored at a concrete
  `start` location instance and uses `resolveChildPathNodes` to resolve the
  exact live descendant route-node chain below that start node at navigation
  time.
- `resolveChildPathNodes` is not just a predicate. It returns the concrete
  route-node path to append below `start`, which avoids ambiguous first-match
  routing when multiple descendants could satisfy the same leaf match.
- `FirstChildRouteTarget(...)` is the explicit first-match fallback. It starts
  from the current active leaf and walks descendants depth-first until its
  predicate matches.

Preferred pattern:

```dart
node.routeToChildAbc(context, c: 'see');
```

Use the lower-level target form when you need to compose or store the target:

```dart
router.routeTo(node.childAbcTarget(c: 'see'));
```

If the route is ambiguous on purpose and you explicitly want first-match
relative routing, use the generated fallback:

```dart
node.routeToFirstChildAbc(context, c: 'see');
```

Important: `routeToFirstChildX(...)` is only generated when all ambiguous
matching descendants still collapse to the same generated helper signature.
So the only remaining ambiguity is which matching descendant will be chosen
first at runtime. The helper is not generated when one branch would require
extra path/query parameters or incompatible parameter metadata.

That means you can navigate either with:

```dart
router.routeToAbc(id: 'test', b: .value('bee'), c: .value('see'));
```

or:

```dart
router.routeTo(AbcRouteTarget(id: 'test', b: .value('bee'), c: .value('see')));
```

Redirects can use the same targets:

```dart
return RedirectTransition(
  AbcRouteTarget(id: 'test', b: .value('bee'), c: .value('see')),
);
```

## Running The Generator

Add `build_runner` to your app's `dev_dependencies`, then run:

```sh
flutter pub run build_runner build --delete-conflicting-outputs
```

Or during development:

```sh
flutter pub run build_runner watch --delete-conflicting-outputs
```

## Example

The package example demonstrates:

- the splash -> a -> ab/abc and ad/adc flow
- a responsive route tree where small screens stack on top of `/a` while
  medium/large screens keep the alphabet sidebar visible in a shell
- an `ShellLocation` that removes one nesting level from a
  `Shell + Location`
  pattern
- override-based `Location<Self>` and `ShellLocation<Self>` nodes with
  constructor-provided children
- direct `Shell(...)` usage for structural navigator boundaries
- typed path and query params
- generated `routeToX(...)` helpers
- generated `XRouteTarget(...)` classes
- generated start-anchored `childXTarget(...)` helpers
- a custom modal page from `builder.page = ...`

Run it from [`example`](example).
