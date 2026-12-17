import SwiftUI

struct ActivityView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.jobs.isEmpty {
            ContentUnavailableView("Nothing printed yet", systemImage: "clock", description: Text("Jobs you print from any app appear here."))
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    let active = model.activeJobs, done = model.jobs.filter { !$0.state.isActive }
                    if !active.isEmpty { group("In progress", active) }
                    if !done.isEmpty { group("Finished", Array(done.prefix(50))) }
                }
                .padding(20)
                .frame(maxWidth: 820)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func group(_ title: String, _ jobs: [PrintJob]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.cardTitle).padding(.leading, 4)
            Card(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(jobs) { job in
                        JobRow(job: job).padding(.horizontal, 18).padding(.vertical, 12)
                        if job.id != jobs.last?.id { Divider().padding(.leading, 56) }
                    }
                }
            }
        }
    }
}

struct JobRow: View {
    @Environment(AppModel.self) private var model
    let job: PrintJob
    var compact = false

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(tint).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(job.title).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if job.state.isActive {
                Button("Cancel") { model.cancel(job) }.controlSize(.small)
            }
        }
    }

    private var detail: String {
        let when = (job.finished ?? job.created).formatted(.relative(presentation: .named))
        let name = model.printers.first { $0.id == job.printerID }?.name ?? job.printerID
        return compact || model.printers.count < 2 ? "\(job.state.label), \(when)" : "\(job.state.label), \(when), \(name)"
    }
    private var symbol: String {
        switch job.state {
        case .completed: return "checkmark.circle.fill"
        case .canceled: return "xmark.circle"
        case .aborted, .stopped: return "exclamationmark.triangle.fill"
        case .processing: return "printer.fill"
        case .pending, .held: return "clock"
        }
    }
    private var tint: Color {
        switch job.state {
        case .completed: return .green
        case .aborted, .stopped: return .orange
        case .processing: return .accentColor
        default: return .secondary
        }
    }
}
