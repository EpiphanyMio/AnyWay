import MapKit
import SwiftUI

struct MapFocus {
    let id = UUID()
    let points: [Coordinate]
}

extension Coordinate {
    var mapCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    init?(map coordinate: CLLocationCoordinate2D) {
        try? self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
}

struct RouteMap: UIViewRepresentable {
    let focus: MapFocus?
    let points: [Coordinate]
    let trajectory: [Coordinate]
    let variation: Double
    let selected: Coordinate?
    let searchPoint: Coordinate?
    let position: Coordinate?
    let canDrag: Bool
    let reduceMotion: Bool
    let coveredInsets: UIEdgeInsets
    let tap: (Coordinate) -> Void
    let move: (Int, Coordinate) -> Void

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsScale = true
        map.insetsLayoutMarginsFromSafeArea = false
        map.pointOfInterestFilter = .excludingAll
        map.setRegion(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 39.916, longitude: 116.397),
                                         latitudinalMeters: 4_000, longitudinalMeters: 4_000), animated: false)
        let touch = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.didTap(_:)))
        touch.delegate = context.coordinator
        map.addGestureRecognizer(touch)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.update(map)
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: RouteMap
        private var markers: [Int: Marker] = [:]
        private var plotted: [Coordinate] = []
        private var editedPoints: [Coordinate] = []
        private var plottedVariation: Double?
        private var line: MKPolyline?
        private var lastFocus: UUID?
        private var dragEnabled = false
        private let accent = UIColor(red: 0.62, green: 0.51, blue: 0.94, alpha: 1)

        init(parent: RouteMap) { self.parent = parent }

        func update(_ map: MKMapView) {
            if map.layoutMargins != parent.coveredInsets { map.layoutMargins = parent.coveredInsets }
            if let focus = parent.focus, focus.id != lastFocus {
                lastFocus = focus.id
                frame(focus.points, on: map)
            }
            let closed = parent.points.count > 2 && parent.points.first == parent.points.last
            let points = closed ? parent.points.dropLast() : parent.points[...]
            let desired = Set(points.indices).union(parent.selected == nil ? [] : [-1])
                .union(parent.position == nil ? [] : [-2])
                .union(parent.searchPoint == nil ? [] : [-3])
            for index in markers.keys.filter({ !desired.contains($0) }) {
                if let marker = markers.removeValue(forKey: index) { map.removeAnnotation(marker) }
            }
            for index in points.indices { put(points[index], at: index, in: map) }
            if let selected = parent.selected { put(selected, at: -1, in: map) }
            if let position = parent.position { put(position, at: -2, in: map) }
            if let searchPoint = parent.searchPoint { put(searchPoint, at: -3, in: map) }
            if dragEnabled != parent.canDrag {
                dragEnabled = parent.canDrag
                for marker in markers.values where marker.index >= 0 {
                    map.view(for: marker)?.isDraggable = dragEnabled
                }
            }
            guard parent.trajectory != plotted || parent.points != editedPoints || parent.variation != plottedVariation
            else { return }
            plotted = parent.trajectory
            editedPoints = parent.points
            plottedVariation = parent.variation
            let path = plotted.isEmpty ? RoutePreview.sample(points: RouteLoop.closed(editedPoints),
                                                             variationMeters: parent.variation, seed: 42) : plotted
            if let line { map.removeOverlay(line) }
            line = nil
            if path.count > 1 {
                let overlay = MKPolyline(coordinates: path.map(\.mapCoordinate), count: path.count)
                map.addOverlay(overlay)
                line = overlay
            }
        }

        private func put(_ coordinate: Coordinate, at index: Int, in map: MKMapView) {
            if let marker = markers[index] {
                guard map.view(for: marker)?.dragState != .dragging,
                      Coordinate(map: marker.coordinate) != coordinate else { return }
                marker.coordinate = coordinate.mapCoordinate
            } else {
                let marker = Marker(index: index, coordinate: coordinate.mapCoordinate)
                markers[index] = marker
                map.addAnnotation(marker)
            }
        }

        private func frame(_ points: [Coordinate], on map: MKMapView) {
            guard let first = points.first else { return }
            let animated = !parent.reduceMotion && map.window != nil
            if points.count == 1 {
                map.setRegion(MKCoordinateRegion(center: first.mapCoordinate, latitudinalMeters: 1_500,
                                                 longitudinalMeters: 1_500), animated: animated)
                return
            }
            let polyline = MKPolyline(coordinates: points.map(\.mapCoordinate), count: points.count)
            let bounds = polyline.boundingMapRect
            let minimum = 180.0 / MKMetersPerMapPointAtLatitude(max(-85, min(85, first.latitude)))
            let width = max(bounds.width, minimum)
            let height = max(bounds.height, minimum)
            let rect = MKMapRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                                 width: width, height: height)
            let covered = parent.coveredInsets
            let padding = UIEdgeInsets(top: covered.top + 24, left: 30,
                                       bottom: covered.bottom + 24, right: 30)
            map.setVisibleMapRect(rect, edgePadding: padding, animated: animated)
        }

        @objc func didTap(_ gesture: UITapGestureRecognizer) {
            guard let map = gesture.view as? MKMapView,
                  let coordinate = Coordinate(map: map.convert(gesture.location(in: map), toCoordinateFrom: map)) else {
                return
            }
            parent.tap(coordinate)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            var view = touch.view
            while let current = view {
                if current is MKAnnotationView || current is UIControl { return false }
                view = current.superview
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
            guard let marker = annotation as? Marker else { return nil }
            let id = marker.index < 0 ? "location" : "route"
            let view = (mapView.dequeueReusableAnnotationView(withIdentifier: id) as? MKMarkerAnnotationView)
                ?? MKMarkerAnnotationView(annotation: marker, reuseIdentifier: id)
            view.annotation = marker
            view.markerTintColor = marker.index == -2 ? .systemPink : accent
            view.glyphImage = marker.index == -2 ? UIImage(systemName: "location.fill")
                : marker.index == -3 ? UIImage(systemName: "magnifyingglass") : nil
            view.glyphText = marker.index >= 0 && parent.points.count <= 24 ? String(marker.index + 1) : nil
            view.isDraggable = marker.index >= 0 && parent.canDrag
            view.canShowCallout = false
            view.titleVisibility = .hidden
            view.subtitleVisibility = .hidden
            view.displayPriority = marker.index < 0 ? .required : .defaultLow
            view.animatesWhenAdded = !parent.reduceMotion && !marker.hasAppeared
                && (marker.index == -1 || marker.index == -3)
            marker.hasAppeared = true
            view.accessibilityLabel = marker.title
            return view
        }

        func mapView(_ mapView: MKMapView, annotationView view: MKAnnotationView,
                     didChange newState: MKAnnotationView.DragState, fromOldState oldState: MKAnnotationView.DragState) {
            guard let marker = view.annotation as? Marker, marker.index >= 0 else { return }
            switch newState {
            case .starting:
                view.setDragState(.dragging, animated: false)
            case .ending:
                view.setDragState(.none, animated: false)
                if let point = Coordinate(map: marker.coordinate) { parent.move(marker.index, point) }
            case .canceling:
                view.setDragState(.none, animated: false)
                if parent.points.indices.contains(marker.index) {
                    marker.coordinate = parent.points[marker.index].mapCoordinate
                }
            default: break
            }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
            guard let polyline = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKPolylineRenderer(polyline: polyline)
            renderer.strokeColor = accent
            renderer.lineWidth = 4
            renderer.lineCap = .round
            renderer.lineJoin = .round
            return renderer
        }
    }
}

private final class Marker: NSObject, MKAnnotation {
    let index: Int
    @objc dynamic var coordinate: CLLocationCoordinate2D
    var hasAppeared = false

    var title: String? {
        switch index {
        case -3: L("搜索地点")
        case -2: L("当前模拟位置")
        case -1: L("单点目标")
        default: L("路径点 {0}", "\(index + 1)")
        }
    }

    init(index: Int, coordinate: CLLocationCoordinate2D) {
        self.index = index
        self.coordinate = coordinate
    }
}
