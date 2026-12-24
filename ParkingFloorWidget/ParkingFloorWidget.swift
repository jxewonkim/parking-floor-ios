import WidgetKit
import SwiftUI

// ============================================================
// 잠금화면 / 홈화면 위젯: 마지막 주차 층과 장소를 보여줌
// ============================================================

struct ParkingEntry: TimelineEntry {
    let date: Date
    let record: ParkingRecord?
    /// 그 기록을 남긴 장소 이름 (「집」). 장소 밖에서 기록했거나 장소를 지웠으면 nil
    let placeName: String?
}

/// 위젯에 보여줄 데이터를 공급하는 곳
/// 앱이 주차를 저장하거나 장소를 바꿀 때마다 reloadAllTimelines()로 새로 불러가므로 주기적 갱신은 필요 없음 (.never)
struct ParkingProvider: TimelineProvider {
    func placeholder(in context: Context) -> ParkingEntry {
        ParkingEntry(date: .now, record: .preview, placeName: "집")
    }

    func getSnapshot(in context: Context, completion: @escaping (ParkingEntry) -> Void) {
        let entry = Self.currentEntry()
        // 위젯 고르는 화면(미리보기)에선 기록이 없어도 예시를 보여줌
        if entry.record == nil && context.isPreview {
            completion(placeholder(in: context))
        } else {
            completion(entry)
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ParkingEntry>) -> Void) {
        completion(Timeline(entries: [Self.currentEntry()], policy: .never))
    }

    /// 저장소를 새로 읽어서 최신 기록 + 그 기록의 장소 이름을 꺼냄
    private static func currentEntry() -> ParkingEntry {
        let store = ParkingStore()
        let record = store.latest
        return ParkingEntry(date: .now, record: record, placeName: store.place(id: record?.placeID)?.name)
    }
}

struct ParkingWidgetView: View {
    let entry: ParkingEntry
    // 지금 어떤 크기/위치(잠금화면 원형, 사각형 등)에 그려지는지
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: inline
        default: small
        }
    }

    private var label: String { entry.record?.floorLabel ?? "–" }

    // 잠금화면 동그라미: 층만 크게
    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: "car.fill").font(.system(size: 10))
                Text(label)
                    .font(Typo.font(22, .heavy))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
    }

    // 잠금화면 사각형: 층 크게 + 「주차 위치」 / 「집 · 2시간 전」
    private var rectangular: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(label)
                .font(Typo.font(34, .heavy))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            VStack(alignment: .leading, spacing: 1) {
                Text("주차 위치")
                    .font(Typo.font(12, .semibold))
                    .foregroundStyle(.secondary)
                if let record = entry.record {
                    // style: .relative → 「2시간 5분」처럼 시간이 흐르면 위젯이 알아서 갱신. 뒤에 「전」을 붙임
                    Group {
                        if let placeName = entry.placeName {
                            Text("\(placeName) · \(Text(record.parkedAt, style: .relative)) 전")
                        } else {
                            Text("\(Text(record.parkedAt, style: .relative)) 전")
                        }
                    }
                    .font(Typo.font(13, .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    if record.confidence == .low && !record.isUserConfirmed {
                        Text("확인 필요").font(Typo.font(11, .semibold))
                    }
                } else {
                    Text("기록 없음").font(Typo.font(13, .medium))
                }
            }
            Spacer(minLength: 0)
        }
    }

    // 잠금화면 시계 위 한 줄: 「집 B3 주차」 (장소가 없으면 「B3 주차」)
    private var inline: some View {
        Label(inlineText, systemImage: "car.fill")
    }

    private var inlineText: String {
        guard let record = entry.record else { return "주차 기록 없음" }
        if let placeName = entry.placeName {
            return "\(placeName) \(record.floorLabel) 주차"
        }
        return "\(record.floorLabel) 주차"
    }

    // 홈화면 작은 위젯: 위에 장소 이름 작게, 아래에 층 크게 + 주차 시각
    private var small: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.placeName ?? "주차")
                .font(Typo.font(12, .semibold))
                .foregroundStyle(Palette.ink2)
                .lineLimit(1)
            Spacer(minLength: 0)
            Text(label)
                .font(Typo.font(56, .heavy, relativeTo: .largeTitle))
                .monospacedDigit()
                // .tint: 아래 위젯 설정에서 지정한 파랑. 홈 화면을 '색조' 모드로 바꾸면 iOS가 이 숫자만 강조색으로 칠함
                .foregroundStyle(.tint)
                .widgetAccentable()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            if let record = entry.record {
                // 「01.15 09:30」
                Text(ParkingRecord.stampFormatter.string(from: record.parkedAt))
                    .font(Typo.font(12, .medium))
                    .foregroundStyle(Palette.ink3)
                    .monospacedDigit()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

@main
struct ParkingFloorWidget: Widget {
    let kind = "ParkingFloorWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ParkingProvider()) { entry in
            ParkingWidgetView(entry: entry)
                // 층 숫자(.tint)가 쓸 색: 앱 파랑
                .tint(Palette.blue)
                // iOS 17부터 위젯 배경은 이 수정자로 지정해야 함. 앱 바탕색과 같은 연회색
                .containerBackground(Palette.bg, for: .widget)
        }
        .configurationDisplayName("어딨니내차")
        .description("마지막으로 주차한 층과 장소를 보여줘.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .systemSmall])
    }
}
