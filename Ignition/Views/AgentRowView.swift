import SwiftUI

struct AgentRowView: View {
    @EnvironmentObject var manager: LaunchAgentManager
    private let selected: LaunchAgent
    private var agent: LaunchAgent { manager.current(selected) }

    init(agent: LaunchAgent) { selected = agent }

    var body: some View {
        let nickname = manager.nicknames[agent.id]
        HStack(spacing: 8) {
            Image(systemName: agent.domain.icon)
                .font(.caption)
                .foregroundStyle(agent.domain.isSystem ? .tertiary : .secondary)
                .frame(width: 18)
                .help(agent.domain.kind)
                .accessibilityLabel(agent.domain.kind)

            VStack(alignment: .leading, spacing: 2) {
                // The end of a label tells agents apart, so long names lose their start.
                Text(nickname ?? agent.label)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .truncationMode(.head)
                Text(nickname == nil ? agent.context : agent.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 4) {
                    statusWord
                    StateGlyph(state: agent.state)
                }
                Text(agent.trigger)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .fixedSize()
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private var statusWord: some View {
        if let busy = manager.busy[agent.id] {
            Text(busy).foregroundStyle(.secondary)
                .font(.caption.weight(.medium))
        } else if manager.errors[agent.id] != nil {
            Text("Error").foregroundStyle(.red)
                .font(.caption.weight(.medium))
        } else {
            Text(agent.statusWord).foregroundStyle(agent.state.color)
                .font(.caption.weight(.medium))
        }
    }
}

/// The state's symbol, which differs in shape as well as colour.
struct StateGlyph: View {
    let state: AgentState

    var body: some View {
        Image(systemName: state.symbol)
            .font(.system(size: state == .running ? 8 : 11))
            .foregroundStyle(state.color)
            .frame(width: 14)
            .accessibilityLabel(state.title)
    }
}
