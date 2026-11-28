import SwiftUI
import MapKit

struct RouteSelectionView: View {
    @Environment(AppRouter.self) private var router
    @State private var viewModel: RouteSelectionViewModel
    @State private var hasAppeared = false
    @State private var showLocationSearch = false

    init(walkDurationMinutes: Int = 30, customLocation: CustomRouteLocation? = nil) {
        _viewModel = State(
            initialValue: RouteSelectionViewModel(
                walkDurationMinutes: walkDurationMinutes,
                customLocation: customLocation
            )
        )
    }

    var body: some View {
        screenBody
            .analyticsScreen("Route results")
    }

    @ViewBuilder
    private var screenBody: some View {
        ZStack {
            LoooprTheme.Colors.background
                .ignoresSafeArea()

            ScrollView {
                VStack(spacing: LoooprTheme.Spacing.lg) {
                    headerSection
                    durationChip
                    // TODO: v2 — Route filter tabs (Quiet, Parks, Scenic, Cafés)
                    // Restore when route generation tags routes by character type
                    routeList
                }
                .padding(.bottom, LoooprTheme.Spacing.huge + LoooprTheme.Spacing.xxl)
            }
        }
        .navigationBarBackButtonHidden()
        .toolbar(.hidden, for: .navigationBar)
        .task {
            await viewModel.loadRoutes()
            withAnimation(LoooprTheme.Animation.gentle) {
                hasAppeared = true
            }
            // First search with loops (free tier, once per install): let
            // the loops land, then offer Pro. Cancelled if the person has
            // already left this screen.
            if viewModel.takeFirstSearchPaywall() {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, !router.isPaywallPresented,
                      case .routeSelection = router.routeStack.last else { return }
                router.presentPaywall(source: .firstSearch)
            }
        }
        // Routes stream in one at a time. Reveal the list on the first
        // arrival instead of waiting for generation to finish — on the
        // free tier that can be a minute or more of serial MKDirections
        // calls, and the user was staring at skeletons the whole time.
        .onChange(of: viewModel.routes.isEmpty) { _, isEmpty in
            if !isEmpty && !hasAppeared {
                withAnimation(LoooprTheme.Animation.gentle) {
                    hasAppeared = true
                }
            }
        }
    }

    // MARK: - Header (Glassmorphic)

    private var headerSection: some View {
        HStack(spacing: 14) {
            Button {
                router.pop()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(LoooprTheme.Colors.textPrimary)
                    .frame(width: 40, height: 40)
                    .background(LoooprTheme.Colors.surfaceSecondary)
                    .clipShape(Circle())
            }
            .accessibilityIdentifier("routeListBack")

            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.RouteSelection.yourRoutes)
                    .font(.system(size: 20, weight: .heavy, design: .rounded))
                    .tracking(-0.5)
                    .foregroundStyle(LoooprTheme.Colors.textPrimary)

                Text(viewModel.subtitle.uppercased())
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(LoooprTheme.Colors.textTertiary)
            }

            Spacer()
        }
        .padding(.horizontal, LoooprTheme.Spacing.screenHorizontal)
        .padding(.top, LoooprTheme.Spacing.xs)
    }

    // MARK: - Duration Context Chip

    private var durationChip: some View {
        HStack {
            Text("\(RouteSelectionViewModel.formattedMinutes(viewModel.walkDurationMinutes)) \(L10n.RouteSelection.walkLabel)")
                .font(.system(size: 10, weight: .heavy, design: .rounded))
                .tracking(0.8)
                .textCase(.uppercase)
                .foregroundStyle(LoooprTheme.Colors.onSecondaryContainer)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(LoooprTheme.Colors.secondaryContainer)
                .clipShape(Capsule())

            Spacer()
        }
        .padding(.horizontal, LoooprTheme.Spacing.screenHorizontal)
    }

    // MARK: - Route List

    @ViewBuilder
    private var routeList: some View {
        // Skeletons only while nothing has arrived yet. Once the first
        // route streams in, show it — the rest fill in underneath.
        if viewModel.isLoading && viewModel.routes.isEmpty {
            VStack(spacing: LoooprTheme.Spacing.xl) {
                if viewModel.isTakingLong {
                    // Visible waiting state: a slow search must not look
                    // like a frozen screen (users re-tapped and stacked
                    // duplicate searches).
                    HStack(spacing: LoooprTheme.Spacing.sm) {
                        ProgressView()
                        Text(L10n.RouteSelection.stillSearching)
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(LoooprTheme.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
                    .accessibilityElement(children: .combine)
                }
                ForEach(0..<3, id: \.self) { _ in
                    SkeletonRouteCard()
                }
            }
            .animation(LoooprTheme.Animation.gentle, value: viewModel.isTakingLong)
            .padding(.horizontal, LoooprTheme.Spacing.screenHorizontal)
        } else if viewModel.routes.isEmpty {
            emptyState
        } else {
            LazyVStack(spacing: LoooprTheme.Spacing.xl) {
                if viewModel.isShowingOutAndBack || viewModel.isShowingClosestMatches {
                    // No loop of the asked length exists from here (sparse
                    // or hilly area): say so instead of silently showing
                    // a 55-min walk for a 30-min ask. With no loop at all,
                    // say the walk goes out and back on the same road.
                    HStack(alignment: .top, spacing: LoooprTheme.Spacing.sm) {
                        Image(systemName: "info.circle")
                            .foregroundStyle(LoooprTheme.Colors.textSecondary)
                        Text(viewModel.isShowingOutAndBack
                             ? L10n.RouteSelection.outAndBack
                             : L10n.RouteSelection.closestMatches(
                                RouteSelectionViewModel.formattedMinutes(viewModel.walkDurationMinutes)))
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                            .foregroundStyle(LoooprTheme.Colors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
                ForEach(Array(viewModel.routes.enumerated()), id: \.element.id) { index, route in
                    RouteSelectionCard(
                        route: route,
                        isFreeTier: viewModel.isFreeTier,
                        onTapCard: { openDetail(route, source: "map") },
                        onTapPOIRow: { openDetail(route, source: "poi_row") },
                        onStartWalk: { router.navigate(to: .walkNavigation(route)) }
                    )
                    .offset(y: hasAppeared ? 0 : 40)
                    .opacity(hasAppeared ? 1 : 0)
                    .animation(
                        LoooprTheme.Animation.gentle.delay(Double(index) * 0.08),
                        value: hasAppeared
                    )
                }

                if viewModel.isLoading {
                    findingMoreRow
                } else if viewModel.didFindRoutes && viewModel.isFreeTier {
                    if viewModel.lockedRoutes.isEmpty {
                        UpgradeCard {
                            router.presentPaywall(source: .upgradeCard)
                        }
                    } else {
                        // The loops beyond the free two, shown but locked:
                        // free users see what Pro would give them here.
                        LockedRoutesSection(routes: viewModel.lockedRoutes) {
                            viewModel.trackLockedRouteTapped()
                            router.presentPaywall(source: .lockedRoute)
                        }
                    }
                }
            }
            .padding(.horizontal, LoooprTheme.Spacing.screenHorizontal)
        }
    }

    /// Opens the route detail screen. `source` records which part of the
    /// card was tapped (`map` or `poi_row`).
    private func openDetail(_ route: Route, source: String) {
        ServiceContainer.shared.resolve(AnalyticsTracking.self).track(
            .routeSelected(
                routeId: route.id,
                durationMinutes: route.durationMinutes,
                distanceKm: route.distanceKilometers,
                source: source
            )
        )
        router.navigate(to: .routeDetail(route))
    }

    // MARK: - Empty / failed search

    /// Shown when a search ends with nothing to show. Always offers a way
    /// forward (retry, or a longer walk when the short end came up empty);
    /// never the upgrade card — a failed search is not a sales moment.
    private var emptyState: some View {
        VStack(spacing: LoooprTheme.Spacing.md) {
            Image(systemName: viewModel.failure == .locationUnavailable ? "location.slash"
                  : viewModel.failure == .timeout ? "hourglass" : "map")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(LoooprTheme.Colors.textTertiary)

            VStack(spacing: LoooprTheme.Spacing.xs) {
                Text(emptyStateTitle)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(LoooprTheme.Colors.textPrimary)

                Text(emptyStateBody)
                    .font(.system(size: 14, weight: .regular, design: .rounded))
                    .foregroundStyle(LoooprTheme.Colors.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, LoooprTheme.Spacing.lg)

            VStack(spacing: LoooprTheme.Spacing.sm) {
                // No location: "Try again" can't fix that. Let them plan
                // from a place they pick (the same search as on Home), and
                // send them to Settings when access is switched off.
                if viewModel.failure == .locationUnavailable {
                    Button {
                        showLocationSearch = true
                    } label: {
                        Label(L10n.RouteSelection.chooseStartingPoint, systemImage: "mappin.and.ellipse")
                            .font(LoooprTheme.Typography.button)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(LoooprTheme.Colors.primary)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    if viewModel.isLocationPermissionDenied {
                        Button {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        } label: {
                            Text(L10n.RouteSelection.openSettings)
                                .font(LoooprTheme.Typography.button)
                                .foregroundStyle(LoooprTheme.Colors.primary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(LoooprTheme.Colors.primaryLight)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                // A longer walk only helps when no loop fits; it would make
                // a slow (timed-out) search slower still.
                if viewModel.failure != .locationUnavailable,
                   viewModel.failure != .timeout,
                   let longer = viewModel.suggestedLongerMinutes {
                    Button {
                        router.replaceTop(with: .routeSelection(
                            walkMinutes: longer,
                            customLocation: viewModel.searchLocation
                        ))
                    } label: {
                        Text(L10n.RouteSelection.tryLongerWalk(RouteSelectionViewModel.formattedMinutes(longer)))
                            .font(LoooprTheme.Typography.button)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(LoooprTheme.Colors.primary)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if !(viewModel.failure == .locationUnavailable && viewModel.isLocationPermissionDenied) {
                Button {
                    Task { await viewModel.loadRoutes() }
                } label: {
                    Text(L10n.RouteSelection.tryAgain)
                        .font(LoooprTheme.Typography.button)
                        .foregroundStyle(LoooprTheme.Colors.primary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(LoooprTheme.Colors.primaryLight)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, LoooprTheme.Spacing.xl)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, LoooprTheme.Spacing.huge)
        .sheet(isPresented: $showLocationSearch) {
            LocationSearchView(
                onSelectLocation: { selected in
                    router.replaceTop(with: .routeSelection(
                        walkMinutes: viewModel.walkDurationMinutes,
                        customLocation: CustomRouteLocation(from: selected)
                    ))
                },
                onSelectCurrentLocation: {
                    Task { await viewModel.loadRoutes() }
                }
            )
        }
    }

    private var emptyStateTitle: String {
        switch viewModel.failure {
        case .locationUnavailable: return L10n.RouteSelection.locationUnavailableTitle
        case .timeout: return L10n.RouteSelection.searchTimedOutTitle
        default: return L10n.RouteSelection.noRoutesFound
        }
    }

    private var emptyStateBody: String {
        switch viewModel.failure {
        case .timeout:
            return L10n.RouteSelection.searchTimedOutBody
        case .locationUnavailable:
            return viewModel.isLocationPermissionDenied
                ? L10n.RouteSelection.locationDeniedBody
                : L10n.RouteSelection.locationUnavailableBody
        case .generation:
            return L10n.RouteSelection.searchFailedBody
        case .noRoutes, .none:
            return viewModel.suggestedLongerMinutes == nil
                ? L10n.RouteSelection.noRoutesBodyShort
                : L10n.RouteSelection.noRoutesBody
        }
    }

    private var findingMoreRow: some View {
        HStack(spacing: LoooprTheme.Spacing.sm) {
            ProgressView()
                .tint(LoooprTheme.Colors.primary)
            Text(L10n.RouteSelection.findingMore)
                .font(LoooprTheme.Typography.subheadline)
                .foregroundStyle(LoooprTheme.Colors.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, LoooprTheme.Spacing.md)
    }
}

// MARK: - Upgrade Card (free tier)

/// Shown under the free-tier routes once generation finishes. Deliberately
/// a card in the same family as the route cards rather than a banner: it
/// reads as "here's what the next slot would be", not as an ad.
/// Free tier: the loops found beyond the free limit, as compact locked
/// rows (blurred map, distance and time, lock). Any tap opens the paywall.
private struct LockedRoutesSection: View {
    let routes: [Route]
    let onUnlock: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: LoooprTheme.Spacing.md) {
            VStack(alignment: .leading, spacing: LoooprTheme.Spacing.xxs) {
                Text(L10n.RouteSelection.lockedTitle(count: routes.count))
                    .font(.system(size: 20, weight: .heavy, design: .rounded))
                    .tracking(-0.4)
                    .foregroundStyle(LoooprTheme.Colors.textPrimary)
                Text(L10n.RouteSelection.lockedBody)
                    .font(LoooprTheme.Typography.subheadline)
                    .foregroundStyle(LoooprTheme.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 0) {
                ForEach(Array(routes.enumerated()), id: \.element.id) { index, route in
                    Button(action: onUnlock) {
                        LockedRouteRow(route: route)
                    }
                    .buttonStyle(.plain)
                    if index < routes.count - 1 {
                        Divider().padding(.leading, 84)
                    }
                }
            }
            .background(LoooprTheme.Colors.surface)
            .clipShape(RoundedRectangle(cornerRadius: LoooprTheme.Radius.lg))
            .loooprShadow(LoooprTheme.Shadows.sm)

            Button(action: onUnlock) {
                HStack(spacing: 8) {
                    Image(systemName: "lock.open.fill")
                        .font(.system(size: 14, weight: .bold))
                    Text(L10n.RouteSelection.lockedCTA)
                        .font(LoooprTheme.Typography.button)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(LoooprTheme.Colors.primary)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("lockedRoutesCTA")
        }
        .padding(.top, LoooprTheme.Spacing.xs)
    }
}

private struct LockedRouteRow: View {
    let route: Route

    var body: some View {
        HStack(spacing: LoooprTheme.Spacing.md) {
            ZStack {
                RouteMapPreview(route: route, color: AppTheme.routeColor(for: route.colorIndex))
                    .frame(width: 60, height: 60)
                    .blur(radius: 4)
                    .allowsHitTesting(false)
                Image(systemName: "lock.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(LoooprTheme.Colors.primary)
                    .frame(width: 30, height: 30)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .frame(width: 60, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: LoooprTheme.Radius.md))

            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.RouteSelection.lockedRowTitle)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(LoooprTheme.Colors.textPrimary)
                Text("\(route.distanceKilometers.formattedDistanceFromKm()) · \(route.paceAdjustedDurationLabel)")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(LoooprTheme.Colors.textSecondary)
            }

            Spacer(minLength: 0)

            Text("PRO")
                .font(.system(size: 10, weight: .heavy, design: .rounded))
                .tracking(0.8)
                .foregroundStyle(LoooprTheme.Colors.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(LoooprTheme.Colors.primaryLight.opacity(0.5))
                .clipShape(Capsule())
        }
        .padding(.horizontal, LoooprTheme.Spacing.md)
        .padding(.vertical, LoooprTheme.Spacing.sm)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(L10n.RouteSelection.lockedCTA)
    }
}

private struct UpgradeCard: View {
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .top, spacing: LoooprTheme.Spacing.md) {
                Image(systemName: "crown.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(LoooprTheme.Colors.primary)
                    .frame(width: 44, height: 44)
                    .background(LoooprTheme.Colors.primaryLight)
                    .clipShape(Circle())

                VStack(alignment: .leading, spacing: LoooprTheme.Spacing.xxs) {
                    Text(L10n.RouteSelection.upgradeTitle)
                        .font(LoooprTheme.Typography.headline)
                        .foregroundStyle(LoooprTheme.Colors.textPrimary)

                    Text(L10n.RouteSelection.upgradeBody)
                        .font(LoooprTheme.Typography.subheadline)
                        .foregroundStyle(LoooprTheme.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 4) {
                        Text(L10n.RouteSelection.upgradeCTA)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .font(LoooprTheme.Typography.button)
                    .foregroundStyle(LoooprTheme.Colors.primary)
                    .padding(.top, LoooprTheme.Spacing.xs)
                }

                Spacer(minLength: 0)
            }
            .padding(LoooprTheme.Spacing.md)
            .background(LoooprTheme.Colors.surface)
            .clipShape(RoundedRectangle(cornerRadius: LoooprTheme.Radius.lg))
            .overlay(
                RoundedRectangle(cornerRadius: LoooprTheme.Radius.lg)
                    .strokeBorder(LoooprTheme.Colors.primaryLight, lineWidth: 1.5)
            )
            .loooprShadow(LoooprTheme.Shadows.sm)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Route Selection Card (Organic Editorial)

private struct RouteSelectionCard: View {
    let route: Route
    /// Free tier: the "along this loop" row says cafés come with Pro.
    let isFreeTier: Bool
    let onTapCard: () -> Void
    /// The "along this loop" row. Opens the same route detail as the map.
    let onTapPOIRow: () -> Void
    let onStartWalk: () -> Void

    private var routeColor: Color {
        AppTheme.routeColor(for: route.colorIndex)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // ── Map Image ──
            Button(action: onTapCard) {
                ZStack(alignment: .bottomTrailing) {
                    RouteMapPreview(route: route, color: routeColor)
                        .frame(height: 200)
                        .clipped()

                    // Subtle bottom gradient for depth
                    VStack {
                        Spacer()
                        LinearGradient(
                            colors: [
                                Color.black.opacity(0.12),
                                Color.clear
                            ],
                            startPoint: .bottom,
                            endPoint: .top
                        )
                        .frame(height: 60)
                    }

                    // Says the map opens: without it the map read as a
                    // picture and people missed the route detail screen.
                    ViewMapPill()
                        .padding(LoooprTheme.Spacing.sm)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("routeCardMap")

            // ── Content Area ──
            VStack(alignment: .leading, spacing: LoooprTheme.Spacing.md) {
                // Route name — editorial bold
                Text(route.displayName)
                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                    .tracking(-0.5)
                    .foregroundStyle(LoooprTheme.Colors.textPrimary)
                    .lineLimit(2)

                // Description
                Text("\(route.paceAdjustedDurationLabel) \(L10n.RouteSelection.loopLabel)")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(LoooprTheme.Colors.textSecondary)

                // Ferry notice — shown when the route includes a ferry crossing
                if route.containsFerry {
                    HStack(spacing: 6) {
                        Image(systemName: "ferry")
                            .font(.system(size: 12, weight: .semibold))
                        Text(L10n.RouteSelection.includesFerry)
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .tracking(0.3)
                    }
                    .foregroundStyle(LoooprTheme.Colors.info)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(LoooprTheme.Colors.infoContainer.opacity(0.7))
                    .clipShape(Capsule())
                }

                // ── Stats Grid ──
                HStack(spacing: 0) {
                    RouteStatItem(
                        icon: "figure.walk",
                        label: L10n.RouteSelection.statDistance,
                        value: route.distanceKilometers.formattedDistanceFromKm()
                    )

                    RouteStatItem(
                        icon: "clock",
                        label: L10n.RouteSelection.statTime,
                        value: route.paceAdjustedDurationLabel
                    )

                }
                .padding(.vertical, LoooprTheme.Spacing.md)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(LoooprTheme.Colors.border)
                        .frame(height: 1)
                }
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(LoooprTheme.Colors.border)
                        .frame(height: 1)
                }

                // ── What the map screen holds ──
                RoutePOIRow(isFreeTier: isFreeTier, action: onTapPOIRow)

                // ── Start Walk CTA (Gradient) ──
                Button(action: onStartWalk) {
                    HStack(spacing: 10) {
                        Text(L10n.RouteSelection.startWalk)
                            .font(.system(size: 18, weight: .heavy, design: .rounded))
                            .tracking(-0.3)

                        Image(systemName: "play.fill")
                            .font(.system(size: 16, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 60)
                    .background(
                        LinearGradient(
                            colors: [Color(hex: "#1B5E20"), Color(hex: "#66BB6A")],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .clipShape(Capsule())
                    .shadow(color: LoooprTheme.Colors.primary.opacity(0.2), radius: 12, y: 6)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 20)
        }
        .background(LoooprTheme.Colors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .shadow(
            color: Color(hex: "#176a21").opacity(0.08),
            radius: 32,
            x: 0,
            y: 12
        )
    }
}

// MARK: - View Map Pill

private struct ViewMapPill: View {
    var body: some View {
        HStack(spacing: 6) {
            Text(L10n.RouteSelection.viewMap)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(LoooprTheme.Colors.textPrimary)
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(LoooprTheme.Colors.primary)
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(LoooprTheme.Colors.surface, in: Capsule())
        .shadow(color: Color.black.opacity(0.16), radius: 6, y: 2)
    }
}

// MARK: - "Along this loop" row

/// Texts of the route card's "along this loop" row. No counts on purpose:
/// sights and cafés are only fetched on the route detail screen (cafés
/// only for Pro), so the card names what is there, not how many.
enum RouteCardPOIRowText {
    static func title(isFreeTier: Bool) -> String {
        isFreeTier ? L10n.RouteSelection.poiRowTitleFree : L10n.RouteSelection.poiRowTitlePro
    }

    static func subtitle(isFreeTier: Bool) -> String {
        isFreeTier ? L10n.RouteSelection.poiRowSubtitleFree : L10n.RouteSelection.poiRowSubtitlePro
    }
}

private struct RoutePOIRow: View {
    let isFreeTier: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: LoooprTheme.Spacing.sm) {
                icons

                VStack(alignment: .leading, spacing: 2) {
                    Text(RouteCardPOIRowText.title(isFreeTier: isFreeTier))
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(LoooprTheme.Colors.textPrimary)
                    Text(RouteCardPOIRowText.subtitle(isFreeTier: isFreeTier))
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(LoooprTheme.Colors.textSecondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(LoooprTheme.Colors.primary)
            }
            .padding(.horizontal, LoooprTheme.Spacing.sm)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .background(LoooprTheme.Colors.surfaceTint)
            .clipShape(RoundedRectangle(cornerRadius: LoooprTheme.Radius.lg))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("routeCardPOIRow")
    }

    /// A sight star (the same yellow star as on the route map) and, next
    /// to it, a cup for Pro or a lock on the free tier.
    private var icons: some View {
        HStack(spacing: -10) {
            Image(systemName: "star.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Color.yellow, in: Circle())
                .overlay(Circle().stroke(LoooprTheme.Colors.surfaceTint, lineWidth: 2))
                .zIndex(isFreeTier ? 0 : 1)

            Image(systemName: isFreeTier ? "lock.fill" : "cup.and.saucer.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isFreeTier ? LoooprTheme.Colors.textSecondary : LoooprTheme.Colors.routeDot)
                .frame(width: 34, height: 34)
                .background(LoooprTheme.Colors.surface, in: Circle())
                .overlay(
                    Circle().strokeBorder(
                        isFreeTier ? LoooprTheme.Colors.borderStrong : LoooprTheme.Colors.routeDot,
                        lineWidth: 1.5
                    )
                )
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Route Stat Item

private struct RouteStatItem: View {
    let icon: String
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(LoooprTheme.Colors.primary.opacity(0.7))

            Text(label)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .tracking(-0.2)
                .textCase(.uppercase)
                .foregroundStyle(LoooprTheme.Colors.textSecondary)

            Text(value)
                .font(.system(size: 18, weight: .heavy, design: .rounded))
                .tracking(-0.3)
                .foregroundStyle(LoooprTheme.Colors.textPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Skeleton Card (Organic Editorial)

private struct SkeletonRouteCard: View {
    @State private var shimmerPhase: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Image placeholder
            RoundedRectangle(cornerRadius: 0)
                .fill(LoooprTheme.Colors.surfaceContainer)
                .frame(height: 200)

            // Content placeholder
            VStack(alignment: .leading, spacing: 14) {
                // Title
                RoundedRectangle(cornerRadius: LoooprTheme.Radius.sm)
                    .fill(LoooprTheme.Colors.surfaceContainer)
                    .frame(width: 200, height: 22)

                // Description
                RoundedRectangle(cornerRadius: LoooprTheme.Radius.sm)
                    .fill(LoooprTheme.Colors.surfaceContainer)
                    .frame(width: 120, height: 14)

                // Stats row
                HStack(spacing: 12) {
                    ForEach(0..<3, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 6) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(LoooprTheme.Colors.surfaceContainer)
                                .frame(width: 22, height: 22)
                            RoundedRectangle(cornerRadius: 4)
                                .fill(LoooprTheme.Colors.surfaceContainer)
                                .frame(width: 60, height: 10)
                            RoundedRectangle(cornerRadius: 4)
                                .fill(LoooprTheme.Colors.surfaceContainer)
                                .frame(width: 50, height: 18)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.vertical, LoooprTheme.Spacing.sm)

                // Button placeholder
                RoundedRectangle(cornerRadius: 16)
                    .fill(LoooprTheme.Colors.surfaceContainer)
                    .frame(height: 56)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 20)
        }
        .background(LoooprTheme.Colors.surface)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .shadow(
            color: Color(hex: "#176a21").opacity(0.08),
            radius: 32,
            x: 0,
            y: 12
        )
        .opacity(shimmerPhase ? 0.55 : 1.0)
        .animation(
            .easeInOut(duration: 1.0).repeatForever(autoreverses: true),
            value: shimmerPhase
        )
        .onAppear { shimmerPhase = true }
    }
}
