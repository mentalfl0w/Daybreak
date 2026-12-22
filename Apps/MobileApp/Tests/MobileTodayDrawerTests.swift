import SwiftUI
import Testing
import UIKit
@testable import DaybreakMobile

@MainActor
struct MobileTodayDrawerTests {
    @Test(arguments: ["zh-Hans", "en", "ja"])
    func toolbarTitleResistsIconWidth(locale: String) throws {
        for size in [DynamicTypeSize.large, .accessibility1] {
            let title = TodayToolbarTitle()
                .environment(\.locale, Locale(identifier: locale))
                .dynamicTypeSize(size)
            let renderer = ImageRenderer(content: title)
            let natural = try #require(renderer.cgImage)
            renderer.proposedSize = ProposedViewSize(width: 40, height: 44)
            let constrained = try #require(renderer.cgImage)
            #expect(constrained.width == natural.width)
            #expect(constrained.height == natural.height)
            #expect(constrained.width > 40)
        }
    }

    private func height(of view: some View, width: CGFloat, available: CGFloat) throws -> CGFloat {
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(width: width, height: available)
        return CGFloat(try #require(renderer.cgImage).height)
    }

    @Test(arguments: [CGFloat(320), 370, 460])
    func collapsedDrawerFitsCurrentSummaryBeforeMeasurement(width: CGFloat) throws {
        let available: CGFloat = 510
        let fact = "第一行\n第二行\n第三行\n第四行"
        let quickFact = TodaySourceQuickFactView(text: fact, compact: true)
        let full = TodaySourceQuickFactView(text: fact, compact: false)
        let fullHeight = try height(of: full, width: width, available: available)
        #expect(try height(of: quickFact, width: width, available: available) == fullHeight)

        for hasFact in [false, true] {
            let summary = VStack(spacing: 0) {
                Text("日期").frame(height: 28)
                if hasFact { quickFact }
            }
            let viewport = MobileTodayDrawerViewport(
                heights: TodayDrawerHeights(summary: 84, preferred: 420, available: available),
                bottomInset: 12, isExpanded: false, dragTranslation: nil
            ) {
                Text("标题").frame(height: 44)
            } summary: {
                summary
            } details: {
                Color.blue
            }
            let expected = try height(of: summary, width: width, available: available) + 44 + 12
            let actual = try height(of: viewport, width: width, available: available)
            #expect(actual == expected)
        }
    }

    @Test func shortWindowUsesScrollableFallbackAndDragRespectsVisibleHeight() throws {
        let available: CGFloat = 154
        func viewport(headerHeight: CGFloat, translation: CGFloat?) -> some View {
            MobileTodayDrawerViewport(
                heights: TodayDrawerHeights(summary: 84, preferred: 150, available: available),
                bottomInset: 12, isExpanded: false, dragTranslation: translation
            ) {
                Color.red.frame(height: 44)
            } summary: {
                Text("来源速览").frame(height: headerHeight)
            } details: {
                Color.blue
            }
        }
        let overflow = try height(of: viewport(headerHeight: 260, translation: nil), width: 340, available: available)
        let dragging = try height(of: viewport(headerHeight: 72, translation: -40), width: 340, available: available)
        #expect(overflow == available)
        #expect(dragging == 124)
    }

    @Test func handleIdentitySurvivesDraggingAndSettlingInBothDirections() throws {
        func viewport(expanded: Bool, translation: CGFloat?) -> some View {
            MobileTodayDrawerViewport(
                heights: TodayDrawerHeights(summary: 84, preferred: 360, available: 400),
                bottomInset: 12, isExpanded: expanded, dragTranslation: translation
            ) {
                Color.clear.frame(height: 44).background(DrawerTestMarker(tag: 7113))
            } summary: {
                Text("摘要")
            } details: {
                ScrollView { Text("详情") }
            }
            .frame(width: 320, height: 400, alignment: .bottom)
        }

        let host = UIHostingController(rootView: viewport(expanded: false, translation: nil))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let handle = try #require(host.view.viewWithTag(7113))

        for (expanded, translation) in [
            (false, CGFloat?.some(-20)),
            (false, CGFloat?.some(-100)),
            (true, nil),
            (true, CGFloat?.some(20)),
            (true, CGFloat?.some(100)),
            (false, nil)
        ] {
            host.rootView = viewport(expanded: expanded, translation: translation)
            host.view.layoutIfNeeded()
            #expect(host.view.viewWithTag(7113) === handle)
        }
    }

    @Test(arguments: [
        CGSize(width: 320, height: 230),
        CGSize(width: 240, height: 154),
        CGSize(width: 180, height: 110)
    ])
    func expandedDrawerKeepsHandleFixedAndActionsReachable(size: CGSize) throws {
        func viewport(size: CGSize) -> some View {
            MobileTodayDrawerViewport(
                // The previous collapsed measurement can be from another window size.
                heights: TodayDrawerHeights(summary: 84, preferred: size.height, available: size.height),
                bottomInset: 12, isExpanded: true, dragTranslation: nil
            ) {
                Color.clear.frame(height: 44).background(DrawerTestMarker(tag: 7111))
            } summary: {
                Text(String(repeating: "很长的来源介绍 ", count: 40))
                    .fixedSize(horizontal: false, vertical: true)
            } details: {
                ScrollView {
                    VStack(alignment: .leading) {
                        Text(String(repeating: "很长的来源摘要 ", count: 40))
                        Button("预览") {}
                            .frame(height: 44)
                            .background(DrawerTestMarker(tag: 7112))
                    }
                }
            }
            .dynamicTypeSize(.accessibility5)
            .frame(width: size.width, height: size.height)
        }

        let initialSize = CGSize(width: 400, height: 500)
        let host = UIHostingController(rootView: viewport(size: initialSize))
        let window = UIWindow(frame: CGRect(origin: .zero, size: initialSize))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()

        window.frame = CGRect(origin: .zero, size: size)
        host.view.frame = window.bounds
        host.rootView = viewport(size: size)
        host.view.layoutIfNeeded()

        func scrollView(in view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView { return scroll }
            return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
        }

        let scroll = try #require(scrollView(in: host.view))
        let handle = try #require(host.view.viewWithTag(7111))
        let action = try #require(host.view.viewWithTag(7112))
        let handleFrame = handle.convert(handle.bounds, to: host.view)
        #expect(scroll.bounds.height > 0)
        #expect(scroll.contentSize.height > scroll.bounds.height)
        #expect(!scroll.bounds.intersects(action.convert(action.bounds, to: scroll)))

        scroll.setContentOffset(
            CGPoint(x: 0, y: scroll.contentSize.height - scroll.bounds.height),
            animated: false
        )
        scroll.layoutIfNeeded()

        #expect(scroll.bounds.intersects(action.convert(action.bounds, to: scroll)))
        #expect(handle.convert(handle.bounds, to: host.view) == handleFrame)
    }
}

private struct DrawerTestMarker: UIViewRepresentable {
    let tag: Int

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.tag = tag
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}
