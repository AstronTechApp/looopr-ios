import SwiftUI

struct SharedRouteView: View {
    let routeID: UUID

    @State private var route: Route?
    @State private var error: String?
    @State private var isLoading = true

    var body: some View {
        screenBody
            .analyticsScreen("Shared route")
    }

    @ViewBuilder
    private var screenBody: some View {
        Group {
            if isLoading {
                LoadingStateView(message: L10n.SharedRoute.loading)
            } else if let route {
                RouteDetailView(route: route)
            } else {
                EmptyStateView(
                    title: L10n.SharedRoute.notFoundTitle,
                    subtitle: error ?? L10n.SharedRoute.notFoundSubtitle,
                    systemImage: "map.fill"
                )
            }
        }
        .task {
            await loadRoute()
        }
    }

    private func loadRoute() async {
        guard let service = ServiceContainer.shared.resolveOptional(RouteShareService.self) else {
            error = "Sharing is not configured."
            isLoading = false
            return
        }

        do {
            route = try await service.fetchSharedRoute(id: routeID)
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }
}
