import SwiftUI
import CoreLocation
import NMapsMap

// ============================================================
// 네이버 지도 (NMFMapView)를 SwiftUI에서 쓰는 공용 부품
// 홈 지도 띠 · 지도 화면 · 장소 추가에서 같이 씀
// 지도는 "보는 용도"라 판정 로직엔 섞지 않음
// ============================================================

/// 지도에 찍을 핀
enum MapPin: Identifiable, Equatable {
    case place(Place)                         // 파란 원 + 이름 첫 글자
    case parking(ParkingRecord, Place?)       // 남색 태그 「B3」 + 차 글리프

    var id: String {
        switch self {
        case .place(let place): "place-\(place.id)"
        case .parking(let record, _): "parking-\(record.id)"
        }
    }

    /// 핀 위치. 주차 핀은 기록 좌표, 좌표 없는 옛 기록이면 장소 좌표
    var coordinate: CLLocationCoordinate2D? {
        switch self {
        case .place(let place): place.coordinate
        case .parking(let record, let place): record.coordinate ?? place?.coordinate
        }
    }
}

/// 반경 고리 (장소 추가 · 편집 때만)
struct MapRing: Equatable {
    var latitude: Double
    var longitude: Double
    var radius: Double
}

/// 카메라 위치 요청. 값이 바뀔 때만 카메라를 움직임 (SwiftUI가 다시 그릴 때마다 튀지 않게)
enum MapCamera: Equatable {
    case fitAll                                        // 모든 핀이 들어오게
    case fitPlace(UUID)                                // 그 장소 핀 + 그 장소 주차 핀이 들어오게 (홈 지도 띠)
    case place(UUID)                                   // 그 장소 핀으로
    case center(latitude: Double, longitude: Double)   // 특정 좌표로 (장소 추가 1단계)
}

struct NaverMapView: UIViewRepresentable {
    var pins: [MapPin]
    var ring: MapRing? = nil
    /// false면 손으로 못 움직임 + 탭이 지도 뒤(카드 버튼)로 넘어감
    var interactive: Bool = true
    var camera: MapCamera = .fitAll
    var onPinTap: ((MapPin) -> Void)? = nil
    /// 지도를 끌다가 멈췄을 때 가운데 좌표 (장소 추가 1단계 "가운데 고정 핀")
    var onCameraIdle: ((CLLocationCoordinate2D) -> Void)? = nil
    /// 네이버 로고 위치. 네이버 약관상 로고가 가려지면 안 돼서, 위에 덮이는 게 있는 화면은 옮겨야 함
    var logoAlign: NMFLogoAlign = .leftBottom
    var logoMargin: UIEdgeInsets = .zero
    /// 핀 여러 개에 맞출 때 가장자리 여백. 핀 그림 높이 · 위에 덮이는 유리 줄만큼 띄움
    var fitPadding = UIEdgeInsets(top: 60, left: 60, bottom: 60, right: 60)

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SizedMapView {
        let mapView = SizedMapView(frame: .zero)
        // 타일이 안 올 때(지하 · 오프라인 · 키 없음) 보이는 바탕색 → 흰 화면 대신 회색 + 핀
        mapView.backgroundColor = UIColor(red: 0xE8 / 255, green: 0xEC / 255, blue: 0xF4 / 255, alpha: 1)
        mapView.isTiltGestureEnabled = false
        mapView.isRotateGestureEnabled = false
        // 너무 가까이 확대되지 않게 (핀 두 개가 거의 같은 자리일 때)
        mapView.maxZoomLevel = 18
        mapView.addCameraDelegate(delegate: context.coordinator)
        return mapView
    }

    func updateUIView(_ mapView: SizedMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        mapView.isUserInteractionEnabled = interactive
        mapView.isScrollGestureEnabled = interactive
        mapView.isZoomGestureEnabled = interactive
        mapView.logoAlign = logoAlign
        mapView.logoMargin = logoMargin
        coordinator.applyPins(pins, on: mapView)
        // 크기가 0인 순간에 카메라를 옮기면 중심이 왼쪽 위로 틀어짐 → 크기가 잡힌 뒤에 적용
        mapView.whenSized {
            // 카메라 요청을 먼저 적용하고, 고리가 있으면 고리에 맞춘 확대가 마지막에 이기도록
            coordinator.applyCamera(camera, pins: pins, on: mapView)
            coordinator.applyRing(ring, on: mapView)
        }
    }

    /// 화면 크기가 정해진 뒤에 할 일을 미뤄 둘 수 있는 지도
    final class SizedMapView: NMFMapView {
        private var pending: [() -> Void] = []

        /// 이미 크기가 있으면 바로, 아직 0이면 첫 배치(layoutSubviews) 때 실행
        func whenSized(_ work: @escaping () -> Void) {
            if bounds.width > 0 && bounds.height > 0 {
                work()
            } else {
                pending.append(work)
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.width > 0, bounds.height > 0, !pending.isEmpty else { return }
            let work = pending
            pending = []
            work.forEach { $0() }
        }
    }

    // @MainActor: 지도 · 핀 그림은 전부 메인 스레드에서 다룸
    @MainActor
    final class Coordinator: NSObject, NMFMapViewCameraDelegate {
        var parent: NaverMapView?
        private var markers: [String: NMFMarker] = [:]
        private var shownPins: [MapPin] = []
        private var circle: NMFCircleOverlay?
        private var lastCamera: MapCamera?
        private var lastRing: MapRing?

        /// 핀 목록이 바뀌었을 때만 마커를 다시 만듦
        func applyPins(_ pins: [MapPin], on mapView: NMFMapView) {
            guard pins != shownPins else { return }
            shownPins = pins
            markers.values.forEach { $0.mapView = nil }   // mapView = nil → 지도에서 내림
            markers = [:]
            for pin in pins {
                guard let coordinate = pin.coordinate else { continue }
                let marker = NMFMarker(position: NMGLatLng(lat: coordinate.latitude, lng: coordinate.longitude))
                marker.iconImage = NMFOverlayImage(image: PinImage.render(pin))
                marker.anchor = CGPoint(x: 0.5, y: 1)      // 핀 꼬리 끝이 좌표에 오게
                // 주차 핀이 장소 핀 위에 오도록 (같은 자리에 겹칠 때)
                if case .parking = pin { marker.zIndex = 10 }
                marker.touchHandler = { [weak self] _ in
                    self?.parent?.onPinTap?(pin)
                    return true   // true: 이벤트 소비 (지도 탭으로 안 넘김)
                }
                marker.mapView = mapView
                markers[pin.id] = marker
            }
        }

        func applyRing(_ ring: MapRing?, on mapView: NMFMapView) {
            guard let ring else {
                circle?.mapView = nil
                circle = nil
                lastRing = nil
                return
            }
            let overlay = circle ?? NMFCircleOverlay()
            overlay.center = NMGLatLng(lat: ring.latitude, lng: ring.longitude)
            overlay.radius = ring.radius
            overlay.fillColor = UIColor(Palette.blue).withAlphaComponent(0.12)
            overlay.outlineColor = UIColor(Palette.blue)
            overlay.outlineWidth = 1.5
            overlay.mapView = mapView
            circle = overlay
            // 고리가 바뀌면 고리 전체가 화면에 들어오게 카메라를 맞춤 (400m 고리가 잘리지 않게)
            guard ring != lastRing else { return }
            lastRing = ring
            // 반경(m)을 위도·경도 차이로 환산: 위도 1도 ≈ 111.32km, 경도는 위도가 높을수록 좁아짐
            let latDelta = ring.radius / 111_320
            let lngDelta = ring.radius / (111_320 * cos(ring.latitude * .pi / 180))
            let bounds = NMGLatLngBounds(latLngs: [
                NMGLatLng(lat: ring.latitude - latDelta, lng: ring.longitude - lngDelta),
                NMGLatLng(lat: ring.latitude + latDelta, lng: ring.longitude + lngDelta),
            ])
            mapView.moveCamera(NMFCameraUpdate(fit: bounds, padding: 24))
        }

        func applyCamera(_ camera: MapCamera, pins: [MapPin], on mapView: NMFMapView) {
            guard camera != lastCamera else { return }
            lastCamera = camera
            switch camera {
            case .center(let latitude, let longitude):
                mapView.moveCamera(NMFCameraUpdate(scrollTo: NMGLatLng(lat: latitude, lng: longitude), zoomTo: 16))
            case .place(let id):
                let target = pins.first { if case .place(let place) = $0 { place.id == id } else { false } }
                if let coordinate = target?.coordinate {
                    mapView.moveCamera(NMFCameraUpdate(scrollTo: NMGLatLng(lat: coordinate.latitude, lng: coordinate.longitude), zoomTo: 16))
                }
            case .fitAll:
                fit(pins.compactMap(\.coordinate), on: mapView)
            case .fitPlace(let id):
                // 그 장소 핀 + 그 장소 주차 핀만
                let own = pins.filter {
                    switch $0 {
                    case .place(let place): place.id == id
                    case .parking(let record, let place): (place?.id ?? record.placeID) == id
                    }
                }
                fit(own.compactMap(\.coordinate), on: mapView)
            }
        }

        /// 좌표들이 다 들어오게 카메라 맞춤. 하나뿐이면 그 점을 가운데로
        private func fit(_ coordinates: [CLLocationCoordinate2D], on mapView: NMFMapView) {
            let points = coordinates.map { NMGLatLng(lat: $0.latitude, lng: $0.longitude) }
            if points.count == 1, let only = points.first {
                mapView.moveCamera(NMFCameraUpdate(scrollTo: only, zoomTo: 16))
            } else if points.count > 1 {
                let insets = parent?.fitPadding ?? UIEdgeInsets(top: 60, left: 60, bottom: 60, right: 60)
                mapView.moveCamera(NMFCameraUpdate(fit: NMGLatLngBounds(latLngs: points), paddingInsets: insets))
            }
        }

        // 지도를 끌다 멈추면 가운데 좌표를 알려줌
        // nonisolated: SDK가 부르는 함수라 격리 표시를 떼고, SDK가 메인 스레드에서 부르므로 안에서 메인으로 확인
        nonisolated func mapViewCameraIdle(_ mapView: NMFMapView) {
            MainActor.assumeIsolated {
                let target = mapView.cameraPosition.target
                parent?.onCameraIdle?(CLLocationCoordinate2D(latitude: target.lat, longitude: target.lng))
            }
        }
    }
}

// ============================================================
// 핀 그림 (SwiftUI로 그려서 이미지로 변환)
// ============================================================

@MainActor
enum PinImage {
    static func render(_ pin: MapPin) -> UIImage {
        let renderer: ImageRenderer<AnyView>
        switch pin {
        case .place(let place): renderer = ImageRenderer(content: AnyView(PlacePinView(initial: place.initial)))
        case .parking(let record, _): renderer = ImageRenderer(content: AnyView(ParkingPinView(label: record.floorLabel)))
        }
        renderer.scale = 3
        return renderer.uiImage ?? UIImage()
    }
}

/// 장소 핀: 파란 원 34 + 흰 첫 글자 + 아래 삼각 꼬리
struct PlacePinView: View {
    let initial: String

    var body: some View {
        VStack(spacing: -2) {
            Text(initial)
                .font(Typo.font(13, .bold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Palette.blue, in: Circle())
            PinTail(color: Palette.blue)
        }
        // 아래 여백은 0: 꼬리 끝이 그림 맨 아래 = 좌표 위치 (anchor y = 1)
        .padding([.horizontal, .top], 4)
    }
}

/// 주차 핀: 남색 둥근 태그 「🚗 B3」 + 꼬리
struct ParkingPinView: View {
    let label: String

    var body: some View {
        VStack(spacing: -2) {
            HStack(spacing: 4) {
                Image(systemName: "car.fill").font(.system(size: 11, weight: .bold))
                Text(label).font(Typo.font(13, .bold)).monospacedDigit()
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(Palette.navy, in: RoundedRectangle(cornerRadius: 11))
            PinTail(color: Palette.navy)
        }
        .padding([.horizontal, .top], 4)
    }
}

private struct PinTail: View {
    let color: Color

    var body: some View {
        // 아래로 뾰족한 작은 삼각형
        Path { path in
            path.move(to: CGPoint(x: 0, y: 0))
            path.addLine(to: CGPoint(x: 12, y: 0))
            path.addLine(to: CGPoint(x: 6, y: 8))
            path.closeSubpath()
        }
        .fill(color)
        .frame(width: 12, height: 8)
    }
}

// ============================================================
// 지도 인증 상태 + 길 찾기
// ============================================================

/// 네이버 지도 인증 결과를 받는 곳. 델리게이트를 달면 실패 시 SDK 기본 경고창이 안 뜸
/// (키가 없거나 틀려도 앱은 회색 바탕 + 핀으로 계속 동작)
final class MapAuth: NSObject, NMFAuthManagerDelegate {
    static let shared = MapAuth()
    private(set) var lastErrorCode: Int?

    func start() {
        NMFAuthManager.shared().delegate = self
    }

    func authorized(_ state: NMFAuthState, error: Error?) {
        lastErrorCode = (error as NSError?)?.code
    }
}

enum NaverDirections {
    /// 네이버 지도 앱 길 찾기 주소. 앱이 없으면 앱스토어 네이버 지도 페이지
    static func placeURL(latitude: Double, longitude: Double, name: String) -> URL? {
        var components = URLComponents()
        components.scheme = "nmap"
        components.host = "place"
        components.queryItems = [
            URLQueryItem(name: "lat", value: String(latitude)),
            URLQueryItem(name: "lng", value: String(longitude)),
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "appname", value: "com.jaewonkim.parkingfloor"),
        ]
        return components.url
    }

    static let appStoreURL = URL(string: "https://apps.apple.com/app/id311867728")!

    /// 네이버 지도 앱으로 열기, 안 되면 앱스토어
    @MainActor
    static func open(latitude: Double, longitude: Double, name: String) {
        guard let url = placeURL(latitude: latitude, longitude: longitude, name: name) else { return }
        UIApplication.shared.open(url) { opened in
            if !opened { UIApplication.shared.open(appStoreURL) }
        }
    }
}
