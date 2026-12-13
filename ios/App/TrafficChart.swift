import SwiftUI

struct TrafficChart: View {
    let samples: [TrafficPoint]

    private var lastDown: Double {
        samples.last?.down ?? 0
    }

    private var lastUp: Double {
        samples.last?.up ?? 0
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Circle()
                    .fill(AppPalette.accent)
                    .frame(width: 6, height: 6)
                Text("下行")
                Circle()
                    .fill(AppPalette.green)
                    .frame(width: 6, height: 6)
                    .padding(.leading, 7)
                Text("上行")
                Spacer()
                Text("最近 60 秒")
            }
            .font(.system(size: 11))
            .foregroundStyle(AppPalette.muted)
            .padding(.horizontal, 12)
            .padding(.top, 10)

            GeometryReader { geometry in
                let chartRect = CGRect(
                    x: 12,
                    y: 5,
                    width: max(1, geometry.size.width - 24),
                    height: max(1, geometry.size.height - 10)
                )
                Canvas { context, _ in
                    var topLine = Path()
                    topLine.move(to: CGPoint(x: chartRect.minX, y: chartRect.minY))
                    topLine.addLine(to: CGPoint(x: chartRect.maxX, y: chartRect.minY))
                    context.stroke(topLine, with: .color(AppPalette.line), lineWidth: 1)

                    var bottomLine = Path()
                    bottomLine.move(to: CGPoint(x: chartRect.minX, y: chartRect.maxY))
                    bottomLine.addLine(to: CGPoint(x: chartRect.maxX, y: chartRect.maxY))
                    context.stroke(bottomLine, with: .color(AppPalette.line), lineWidth: 1)

                    guard !samples.isEmpty else {
                        context.draw(
                            Text("连接后显示流量走势")
                                .font(.system(size: 11))
                                .foregroundColor(AppPalette.muted),
                            at: CGPoint(x: chartRect.midX, y: chartRect.midY)
                        )
                        return
                    }

                    let maxRate = max(
                        1,
                        max(
                            samples.map(\.down).max() ?? 0,
                            samples.map(\.up).max() ?? 0
                        )
                    )
                    drawPath(
                        values: samples.map(\.down),
                        maxRate: maxRate,
                        rect: chartRect,
                        color: AppPalette.accent,
                        context: &context
                    )
                    drawPath(
                        values: samples.map(\.up),
                        maxRate: maxRate,
                        rect: chartRect,
                        color: AppPalette.green,
                        context: &context
                    )
                }
            }
            .frame(height: 58)

            HStack {
                Spacer()
                Text("↓ \(MobileFormat.rate(lastDown))    ↑ \(MobileFormat.rate(lastUp))")
                    .font(.system(size: 11))
                    .foregroundStyle(AppPalette.muted)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 7)
        }
        .frame(height: 132)
        .background(AppPalette.background)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(AppPalette.line, lineWidth: 1)
        )
    }

    private func drawPath(
        values: [Double],
        maxRate: Double,
        rect: CGRect,
        color: Color,
        context: inout GraphicsContext
    ) {
        guard values.count > 1 else {
            if let value = values.first {
                let y = rect.maxY - rect.height * min(1, value / maxRate)
                var dot = Path()
                dot.addEllipse(in: CGRect(x: rect.minX - 2, y: y - 2, width: 4, height: 4))
                context.fill(dot, with: .color(color))
            }
            return
        }
        let step = rect.width / CGFloat(values.count - 1)
        var path = Path()
        for (index, value) in values.enumerated() {
            let point = CGPoint(
                x: rect.minX + CGFloat(index) * step,
                y: rect.maxY - rect.height * min(1, value / maxRate)
            )
            if index == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        context.stroke(
            path,
            with: .color(color),
            style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
        )
    }
}
