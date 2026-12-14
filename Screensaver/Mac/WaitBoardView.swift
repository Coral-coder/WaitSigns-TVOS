import SwiftUI

enum WaitColors {
    static let background = Color(red: 0.035, green: 0.04, blue: 0.06)
    static let text = Color.white
    static let dim = Color(white: 0.55)
    static let rowLine = Color(white: 0.14)

    static func pill(_ minutes: Int) -> Color {
        if minutes < 20 { return Color(red: 0.20, green: 0.78, blue: 0.35) }
        if minutes < 45 { return Color(red: 1.00, green: 0.84, blue: 0.04) }
        if minutes < 75 { return Color(red: 1.00, green: 0.58, blue: 0.00) }
        return Color(red: 1.00, green: 0.23, blue: 0.19)
    }

    static func pillText(_ minutes: Int) -> Color {
        minutes >= 75 ? .white : Color(red: 0.05, green: 0.05, blue: 0.05)
    }
}

struct WaitBoardView: View {
    @ObservedObject var model: SaverModel

    var body: some View {
        GeometryReader { geo in
            let s = max(min(geo.size.height / 1080, geo.size.width / 1920), 0.05)
            ZStack {
                WaitColors.background
                if let board = model.currentBoard {
                    BoardContent(board: board, scale: s, height: geo.size.height)
                        .id("\(model.index)-\(board.id)")
                        .transition(.opacity)
                } else {
                    Text(statusLine)
                        .font(.system(size: 44 * s, weight: .bold))
                        .foregroundColor(WaitColors.dim)
                        .multilineTextAlignment(.center)
                        .padding(80 * s)
                }
                VStack {
                    Spacer()
                    footer(scale: s)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private var statusLine: String {
        if let p = model.problem { return p }
        return model.loading ? "Getting live waits" : "No rides are posting waits right now"
    }

    @ViewBuilder
    private func footer(scale s: CGFloat) -> some View {
        let parts = footerParts()
        if !parts.isEmpty {
            Text(parts.joined(separator: "  \u{00B7}  "))
                .font(.system(size: 22 * s, weight: .medium))
                .foregroundColor(WaitColors.dim)
                .lineLimit(1)
                .padding(.bottom, 36 * s)
                .padding(.horizontal, 80 * s)
        }
    }

    private func footerParts() -> [String] {
        var parts: [String] = []
        if let updated = model.updated, model.currentBoard != nil {
            let minutes = Int(max(0, model.now.timeIntervalSince(updated)) / 60)
            switch minutes {
            case 0: parts.append("Updated just now")
            case 1: parts.append("Updated 1 min ago")
            default: parts.append("Updated \(minutes) min ago")
            }
            if let p = model.problem { parts.append(p) }
        }
        if let credit = model.credit, model.currentBoard != nil { parts.append(credit) }
        return parts
    }
}

private struct BoardContent: View {
    let board: ParkBoard
    let scale: CGFloat
    let height: CGFloat

    var body: some View {
        let s = scale
        let rowHeight = 78 * s
        let usable = height - 300 * s
        let maxRows = max(1, Int(usable / rowHeight))
        let rows = Array(board.rides.prefix(maxRows))

        VStack(alignment: .leading, spacing: 0) {
            Text(board.name)
                .font(.system(size: 76 * s, weight: .heavy))
                .foregroundColor(WaitColors.text)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.bottom, 28 * s)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, ride in
                HStack(spacing: 24 * s) {
                    Text(ride.name)
                        .font(.system(size: 42 * s, weight: .bold))
                        .foregroundColor(WaitColors.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 16 * s)
                    Text("\(ride.minutes) min")
                        .font(.system(size: 38 * s, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(WaitColors.pillText(ride.minutes))
                        .lineLimit(1)
                        .frame(minWidth: 150 * s)
                        .padding(.horizontal, 20 * s)
                        .padding(.vertical, 6 * s)
                        .background(Capsule().fill(WaitColors.pill(ride.minutes)))
                }
                .frame(height: rowHeight)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(WaitColors.rowLine).frame(height: max(1, 1.5 * s))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 70 * s)
        .padding(.horizontal, 90 * s)
    }
}
