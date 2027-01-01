import SwiftUI

/// The one order of the answers wherever a person says yes or no (2027-01-01, "allow should always be on the right",
/// the Mac's components/Answers.tsx): the no on the left, the plain yes last, on the right. A wider yes ("Allow for
/// this turn") stands between them, or above both where it does not fit, so that Allow keeps its place.
struct AnswerRow<No: View, Wider: View, Yes: View>: View {
    @ViewBuilder let no: No
    @ViewBuilder let wider: Wider
    @ViewBuilder let yes: Yes

    var body: some View {
        if Wider.self == EmptyView.self {
            plain
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { no; wider.fixedSize(horizontal: true, vertical: false); yes }
                VStack(spacing: 4) { wider; plain }
            }
        }
    }

    private var plain: some View { HStack(spacing: 8) { no; yes } }
}

extension AnswerRow where Wider == EmptyView {
    init(@ViewBuilder no: () -> No, @ViewBuilder yes: () -> Yes) {
        self.init(no: no, wider: { EmptyView() }, yes: yes)
    }
}
