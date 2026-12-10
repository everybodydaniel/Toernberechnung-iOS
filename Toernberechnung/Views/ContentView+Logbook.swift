import MapKit
import SwiftUI
import UIKit

private extension View {
    func logbookListRow() -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 14, trailing: 16))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

extension ContentView {
    func logbookTab() -> some View {
        List {
            Text(AppTab.logbook.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.secondary)
                .logbookListRow()

            logbookActionBar
                .logbookListRow()

            if voyageManager.isVoyageActive {
                liveVoyageBanner
                    .logbookListRow()
            }

            if calculations.isEmpty {
                logbookEmptyState
                    .logbookListRow()
            } else {
                ForEach(calculations, id: \.persistentModelID) { record in
                    logbookGlassCard {
                        logbookCard(record)
                    }
                    .logbookListRow()
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                                _ = deleteCalculation(record)
                            }
                        } label: {
                            Label("Löschen", systemImage: "trash.fill")
                        }
                        .tint(.red)
                    }
                }
            }
        }
        .tracksAppHeaderVisibility($logbookHeaderVisible)
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, isPad ? 92 : 76, for: .scrollContent)
        .contentMargins(.bottom, 118, for: .scrollContent)
        .sheet(item: $selectedLogbookRecord) { record in
            LogbookDetailSheet(
                record: record,
                makePDF: { prepareCalculationPDF(record) },
                onSaveNotes: { notes in updateCalculationNotes(record, notes: notes) }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .presentationBackground(Color.appBackground)
            .presentationCornerRadius(30)
        }
        .alert(
            "Löschen fehlgeschlagen",
            isPresented: Binding(
                get: { logbookDeleteError != nil },
                set: { isPresented in
                    if !isPresented { logbookDeleteError = nil }
                }
            )
        ) {
            Button("OK", role: .cancel) {
                logbookDeleteError = nil
            }
        } message: {
            Text(logbookDeleteError ?? "Der Törn konnte nicht gelöscht werden.")
        }
        .alert(
            "PDF konnte nicht erstellt werden",
            isPresented: Binding(
                get: { logbookExportError != nil },
                set: { if !$0 { logbookExportError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { logbookExportError = nil }
        } message: {
            Text(logbookExportError ?? "Bitte versuche es erneut.")
        }
    }

    private var logbookActionBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(calculations.count == 1 ? "1 Törn" : "\(calculations.count) Törns")
                    .font(.system(size: 20, weight: .heavy))
                    .foregroundStyle(Color.appPrimary)
                Text("Planungen und aufgezeichnete Fahrten")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.secondary)
            }
            Spacer()
            logbookPDFTemplateMenu
                .font(.system(size: 13, weight: .bold))
                .appGlassButton(tint: Color.appPrimary)
        }
        .padding(14)
        .appFloatingOverlay(cornerRadius: 22)
    }

    private var logbookEmptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "book.closed.fill")
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(Color.appPrimary)
            Text("Dein Logbuch ist bereit")
                .font(.system(size: 23, weight: .heavy))
            Text("Speichere eine Planung, zeichne eine Fahrt auf oder erstelle eine PDF für den Törnverlauf oder die Stammdaten deines Schiffes.")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.secondary)
                .multilineTextAlignment(.center)
            logbookPDFTemplateMenu
                .appProminentButton(tint: Color.appPrimary)
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 280)
        .appFloatingOverlay(cornerRadius: 28)
    }

    private var logbookPDFTemplateMenu: some View {
        Menu {
            Button {
                exportLogbookTemplate(.voyage)
            } label: {
                Label("Leerer Törnverlauf", systemImage: "doc.badge.plus")
            }
            .accessibilityIdentifier("ExportBlankLogbookPDF")
            Button {
                exportLogbookTemplate(.ship)
            } label: {
                Label("Schiffstagebuch (Stammdaten)", systemImage: "sailboat")
            }
            .accessibilityIdentifier("ExportShipLogbookPDF")
        } label: {
            if logbookExportInProgress {
                HStack(spacing: 7) {
                    ProgressView()
                    Text("PDF wird erstellt")
                }
            } else {
                Label("PDF erstellen", systemImage: "doc.badge.plus")
            }
        }
        .disabled(logbookExportInProgress)
        .accessibilityIdentifier("LogbookPDFTemplateMenu")
    }

    private var liveVoyageBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Color.green)
                .frame(width: 44, height: 44)
                .background(Color.green.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("LIVE-AUFZEICHNUNG")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(Color.secondary)
                Text(voyageManager.activeRoute?.routeName ?? "Aktive Fahrt")
                    .font(.system(size: 15, weight: .bold))
                    .lineLimit(1)
            }
            Spacer()
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let elapsed = Date().timeIntervalSince(voyageManager.voyageStartTime ?? context.date)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Self.formatHMS(elapsed))
                        .font(.system(size: 15, weight: .heavy, design: .monospaced))
                    Text(String(format: "%.1f kn · %.2f nm", locationService.speedKnots, voyageManager.totalDistanceNm))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color.secondary)
                }
            }
        }
        .padding(14)
        .appFloatingOverlay(cornerRadius: 20, tint: Color.green.opacity(0.08))
    }

    private func logbookCard(_ record: CalculationRecord) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(logbookAccent(for: record).opacity(0.14))
                    Image(systemName: record.isActualVoyage ? "location.fill.viewfinder" : "book.pages.fill")
                        .font(.system(size: 21, weight: .bold))
                        .foregroundStyle(logbookAccent(for: record))
                }
                .frame(width: 52, height: 52)

                VStack(alignment: .leading, spacing: 5) {
                    Text(logbookTitle(for: record))
                        .font(.system(size: 21, weight: .heavy))
                        .foregroundStyle(Color.appPrimary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.72)
                    Text(logbookRoute(for: record))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.secondary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                }

                Spacer(minLength: 0)
            }

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    logbookMetricChip(
                        String(format: "%.1f nm", logbookDistance(for: record)),
                        icon: "ruler"
                    )
                    logbookMetricChip(
                        durationText(logbookDurationSeconds(for: record) / 3600),
                        icon: "clock"
                    )
                }
                logbookStatusChip(
                    logbookStatus(for: record),
                    icon: logbookStatusIcon(for: record),
                    tint: logbookStatusColor(for: record)
                )
            }

            Button {
                selectedLogbookRecord = record
            } label: {
                HStack(spacing: 10) {
                    Label("Logbuchdaten anzeigen", systemImage: "chart.xyaxis.line")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .heavy))
                }
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Color.appPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .background(
                    Color.fieldBackground.opacity(0.78),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color(hex: 0x3C82FF).opacity(0.14), lineWidth: 1)
                }
            }
            .buttonStyle(.plain)

            Button {
                exportCalculation(record)
            } label: {
                Label("PDF erstellen", systemImage: "doc.richtext")
                    .font(.system(size: 16, weight: .bold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(.vertical, 13)
            .background(
                LinearGradient(
                    colors: [Color.appPrimary, Color(hex: 0x3C82FF)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: Color(hex: 0x3C82FF).opacity(0.22), radius: 14, y: 8)
        }
    }

    private func logbookGlassCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)

        return content()
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial, in: shape)
            .overlay { shape.stroke(.white.opacity(0.68), lineWidth: 1) }
            .shadow(color: Color.appPrimary.opacity(0.08), radius: 18, y: 10)
    }

    private func logbookMetricChip(_ value: String, icon: String) -> some View {
        Label(value, systemImage: icon)
            .font(.system(size: 12, weight: .bold))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .foregroundStyle(Color.appPrimary)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(
                Color.fieldBackground.opacity(0.78),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color(hex: 0x3C82FF).opacity(0.14), lineWidth: 1)
            }
    }

    private func logbookStatusChip(_ value: String, icon: String, tint: Color) -> some View {
        Label(value, systemImage: icon)
            .font(.system(size: 12, weight: .bold))
            .lineLimit(1)
            .minimumScaleFactor(0.82)
            .foregroundStyle(tint)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(
                tint.opacity(0.11),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(tint.opacity(0.24), lineWidth: 1)
            }
    }

    private func logbookTitle(for record: CalculationRecord) -> String {
        "Törn · \(Self.dateFormatter.string(from: record.createdAt)) · \(Self.timeFormatter.string(from: record.createdAt))"
    }

    private func logbookRoute(for record: CalculationRecord) -> String {
        let start = record.startName.trimmingCharacters(in: .whitespacesAndNewlines)
        let destination = record.destinationName.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(start.isEmpty ? "Start" : start) → \(destination.isEmpty ? "Ziel" : destination)"
    }

    private func logbookDistance(for record: CalculationRecord) -> Double {
        record.isActualVoyage && record.actualDistanceNM > 0
            ? record.actualDistanceNM
            : record.distanceNM
    }

    private func logbookDurationSeconds(for record: CalculationRecord) -> TimeInterval {
        if record.isActualVoyage, record.voyageDurationSeconds > 0 {
            return record.voyageDurationSeconds
        }
        return max(0, record.arrivalAt.timeIntervalSince(record.departureAt))
    }

    private func logbookStatus(for record: CalculationRecord) -> String {
        let status = record.status.trimmingCharacters(in: .whitespacesAndNewlines)
        if !status.isEmpty { return status }
        return record.isActualVoyage ? "Aufgezeichnet" : "Entwurf"
    }

    private func logbookStatusIcon(for record: CalculationRecord) -> String {
        if record.isActualVoyage { return "location.fill.viewfinder" }
        let status = record.status
        if status.localizedCaseInsensitiveContains("nicht") { return "xmark.circle.fill" }
        if status.localizedCaseInsensitiveContains("einschr") { return "exclamationmark.circle.fill" }
        return "checkmark.circle.fill"
    }

    private func logbookStatusColor(for record: CalculationRecord) -> Color {
        if record.isActualVoyage { return Color(hex: 0x0D9488) }
        let status = record.status
        if status.localizedCaseInsensitiveContains("nicht") { return Color.red }
        if status.localizedCaseInsensitiveContains("einschr") { return Color.orange }
        if status.localizedCaseInsensitiveContains("befahrbar") { return Color(hex: 0x15803D) }
        return Color.appPrimary
    }

    private func logbookAccent(for record: CalculationRecord) -> Color {
        record.isActualVoyage ? Color(hex: 0x0D9488) : Color(hex: 0x3C82FF)
    }

    private static func formatHMS(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        return String(format: "%02d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
    }

    @MainActor
    func deleteCalculation(_ record: CalculationRecord) -> Bool {
        let routeTitle = record.routeTitle
        let statement = "DELETE FROM calculations WHERE persistent_model_id = '\(record.persistentModelID)'"

        do {
            try modelContext.transaction {
                modelContext.delete(record)
                writeAudit(
                    action: "DELETE",
                    source: "logbook",
                    statement: statement,
                    status: "ok"
                )
                try modelContext.save()
            }
            logbookDeleteError = nil
            return true
        } catch {
            modelContext.rollback()
            writeAudit(
                action: "DELETE",
                source: "logbook",
                statement: "\(statement) -- route='\(routeTitle)' error='\(error.localizedDescription)'",
                status: "error"
            )
            try? modelContext.save()
            logbookDeleteError = "„\(routeTitle.isEmpty ? "Dieser Törn" : routeTitle)“ konnte nicht gelöscht werden. Bitte versuche es erneut."
            return false
        }
    }

    @MainActor
    func updateCalculationNotes(_ record: CalculationRecord, notes: String) -> Bool {
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let statement = "UPDATE calculations SET notes WHERE persistent_model_id = '\(record.persistentModelID)'"

        do {
            try modelContext.transaction {
                record.notes = trimmed
                writeAudit(
                    action: "UPDATE",
                    source: "logbook",
                    statement: statement,
                    status: "ok"
                )
                try modelContext.save()
            }
            return true
        } catch {
            modelContext.rollback()
            writeAudit(
                action: "UPDATE",
                source: "logbook",
                statement: "\(statement) -- error='\(error.localizedDescription)'",
                status: "error"
            )
            try? modelContext.save()
            return false
        }
    }

    @MainActor
    private func prepareCalculationPDF(_ record: CalculationRecord) -> URL? {
        do {
            let url = try ToernPDFExporter.export(record: record)
            writeAudit(action: "EXPORT", source: "logbook", statement: "EXPORT PDF route='\(record.routeTitle)'", status: "ok")
            return url
        } catch {
            writeAudit(action: "EXPORT", source: "logbook", statement: "EXPORT PDF route='\(record.routeTitle)'", status: "error")
            logbookExportError = "Der Törnverlauf konnte nicht als PDF erstellt werden. Bitte versuche es erneut."
            return nil
        }
    }

    @MainActor
    func exportCalculation(_ record: CalculationRecord) {
        guard let url = prepareCalculationPDF(record) else { return }
        activityShareItem = ActivityShareItem(url: url)
    }

    @MainActor
    private func exportLogbookTemplate(_ template: LogbookPDFTemplate) {
        guard !logbookExportInProgress else { return }
        logbookExportInProgress = true
        logbookExportError = nil
        let defaults = UserDefaults.standard
        let emergencyContacts = crewMembers.compactMap { member -> String? in
            let contact = member.emergencyContact.trimmingCharacters(in: .whitespacesAndNewlines)
            let phone = member.emergencyPhone.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !contact.isEmpty || !phone.isEmpty else { return nil }
            if !contact.isEmpty && !phone.isEmpty { return "\(contact) · \(phone)" }
            return !contact.isEmpty ? contact : phone
        }
        let shipData = ShipLogbookData(
            boatName: defaults.string(forKey: "boatName") ?? "",
            callsign: defaults.string(forKey: "boatCallsign") ?? "",
            draft: defaults.string(forKey: "boatDraft") ?? "1.1",
            length: defaults.string(forKey: "boatLength") ?? "10.5",
            skipperName: crewMembers.first { $0.isOnBoard && $0.role == CrewRoleOption.skipper.rawValue }?.name ?? "",
            emergencyContacts: Array(emergencyContacts.prefix(4))
        )

        Task {
            defer { logbookExportInProgress = false }
            do {
                let url = try await Task.detached(priority: .userInitiated) {
                    switch template {
                    case .voyage:
                        return try ToernPDFExporter.exportBlankTemplate()
                    case .ship:
                        return try ShipLogbookPDFExporter.export(data: shipData)
                    }
                }.value
                activityShareItem = ActivityShareItem(url: url)
                writeAudit(action: "EXPORT", source: "logbook", statement: template.auditStatement, status: "ok")
            } catch {
                writeAudit(action: "EXPORT", source: "logbook", statement: template.auditStatement, status: "error")
                logbookExportError = "Die PDF konnte nicht erstellt werden. Bitte versuche es erneut."
            }
        }
    }
}

private enum LogbookPDFTemplate: Sendable {
    case voyage, ship

    var auditStatement: String {
        switch self {
        case .voyage: return "EXPORT blank logbook template"
        case .ship: return "EXPORT ship logbook master data"
        }
    }
}

private enum LogbookDetailSection: String, CaseIterable, Identifiable {
    case overview = "Übersicht"
    case conditions = "Bedingungen"
    case notes = "Verlauf"
    var id: Self { self }
}

private struct LogbookDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let record: CalculationRecord
    let makePDF: () -> URL?
    let onSaveNotes: (String) -> Bool
    @State private var section = LogbookDetailSection.overview
    @State private var shareItem: ActivityShareItem?
    @State private var isEditingNotes = false
    @State private var notesDraft = ""
    @State private var notesSaveError = false
    @FocusState private var isNotesFieldFocused: Bool

    private var breadcrumbs: [LogbookBreadcrumbPoint] { LogbookBreadcrumbPoint.decode(record.breadcrumbJSON) }
    private var waypointSnapshots: [LogbookWaypointSnapshot] { LogbookWaypointSnapshot.decode(record.waypointSnapshotJSON) }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scrollProxy in
                ScrollView {
                    VStack(spacing: 14) {
                        routeHero
                        Picker("Bereich", selection: $section) {
                            ForEach(LogbookDetailSection.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)

                        Group {
                            switch section {
                            case .overview: overview
                            case .conditions: conditions
                            case .notes: voyageDetails(scrollProxy: scrollProxy)
                            }
                        }
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                    .padding(16)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("Törnverlauf")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button {
                        if isEditingNotes, onSaveNotes(notesDraft) {
                            isNotesFieldFocused = false
                            isEditingNotes = false
                        }
                        guard let url = makePDF() else { return }
                        shareItem = ActivityShareItem(url: url)
                    } label: { Image(systemName: "square.and.arrow.up") }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } }
            }
        }
        .sheet(item: $shareItem) { item in
            ActivityView(activityItems: [item.url])
        }
        .alert("Notizen konnten nicht gespeichert werden", isPresented: $notesSaveError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Bitte versuche es erneut.")
        }
        .onChange(of: section) { _, newValue in
            if newValue != .notes, isEditingNotes {
                isNotesFieldFocused = false
                isEditingNotes = false
            }
        }
        .animation(.easeInOut(duration: 0.22), value: section)
        .animation(.easeInOut(duration: 0.2), value: isEditingNotes)
    }

    private var routeHero: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Label(record.isActualVoyage ? "AUFGEZEICHNETE FAHRT" : "TÖRNVERLAUF", systemImage: record.isActualVoyage ? "location.fill.viewfinder" : "book.pages.fill")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(record.isActualVoyage ? Color.green : Color.appPrimary)
                Spacer()
                Text(record.status.isEmpty ? "Entwurf" : record.status)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.secondary)
            }
            LogbookRouteGraphic(start: record.startName, destination: record.destinationName)
            HStack {
                Label(Self.dateTime.string(from: record.departureAt), systemImage: "arrow.up.circle.fill")
                Spacer()
                Label(Self.dateTime.string(from: record.arrivalAt), systemImage: "flag.circle.fill")
            }
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Color.secondary)
        }
        .padding(18)
        .appFloatingOverlay(cornerRadius: 26)
    }

    private var overview: some View {
        VStack(spacing: 14) {
            if record.isActualVoyage, breadcrumbs.count > 1 {
                LogbookTrackMap(points: breadcrumbs)
                    .frame(height: 210)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                metric("Distanz", value: distanceText, icon: "ruler", tint: Color.appPrimary)
                metric("Dauer", value: durationText, icon: "clock.fill", tint: Color(hex: 0x0D9488))
                metric("Wassertiefe", value: metres(record.wt), icon: "water.waves", tint: Color(hex: 0x0284C7))
                metric("UKC", value: metres(record.wuk), icon: "arrow.down.to.line", tint: record.wuk > 0 ? Color.green : Color.orange)
                if record.isActualVoyage {
                    metric("Ø SOG", value: knots(record.averageSOGKnots), icon: "speedometer", tint: Color(hex: 0x7C3AED))
                    metric("Max. SOG", value: knots(record.maxSOGKnots), icon: "gauge.open.with.lines.needle.67percent.and.arrowtriangle", tint: Color.orange)
                }
            }
        }
    }

    private var conditions: some View {
        VStack(spacing: 10) {
            textPanel("Wetter", value: record.weatherSummary, fallback: "Kein Wetter-Snapshot gespeichert", icon: "cloud.sun.fill", tint: Color.orange)
            textPanel("Gezeiten", value: record.tideSummary, fallback: "Kein BSH-Snapshot gespeichert", icon: "water.waves", tint: Color(hex: 0x0284C7))
            textPanel("Crew", value: record.crewSummary, fallback: "Keine Crew erfasst", icon: "person.3.fill", tint: Color(hex: 0x0D9488))
            textPanel("Fehlendes Wasser", value: metres(record.fmw), fallback: "–", icon: "water.waves.and.arrow.down", tint: Color.orange)
        }
    }

    private func voyageDetails(scrollProxy: ScrollViewProxy) -> some View {
        VStack(spacing: 10) {
            if !waypointSnapshots.isEmpty {
                waypointSnapshotPanel
            }
            notesPanel(scrollProxy: scrollProxy)
            if record.isActualVoyage {
                textPanel("GPS-Aufzeichnung", value: "\(breadcrumbs.count) Wegpunkte · Messwerte sind schreibgeschützt", fallback: "Keine GPS-Punkte gespeichert", icon: "location.fill.viewfinder", tint: Color.green)
            }
        }
    }

    private func notesPanel(scrollProxy: ScrollViewProxy) -> some View {
        let trimmedNotes = record.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "note.text")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Color.appPrimary)
                    .frame(width: 38, height: 38)
                    .background(Color.appPrimary.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 5) {
                    Text("NOTIZEN UND EREIGNISSE")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(Color.secondary)
                    if !isEditingNotes {
                        Text(trimmedNotes.isEmpty ? "Noch keine Notizen vorhanden" : trimmedNotes)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(trimmedNotes.isEmpty ? Color.secondary : Color.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                if !isEditingNotes {
                    Button {
                        notesDraft = record.notes
                        isEditingNotes = true
                        isNotesFieldFocused = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            withAnimation(.easeOut(duration: 0.2)) {
                                scrollProxy.scrollTo("notesPanel", anchor: .bottom)
                            }
                        }
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Color.appPrimary)
                            .frame(width: 36, height: 36)
                            .background(Color.appPrimary.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Notizen bearbeiten")
                    .accessibilityIdentifier("LogbookEditNotesButton")
                }
            }

            if isEditingNotes {
                TextField(
                    "Ereignisse, Beobachtungen, Funkverkehr …",
                    text: $notesDraft,
                    axis: .vertical
                )
                .lineLimit(4...10)
                .font(.system(size: 14, weight: .medium))
                .focused($isNotesFieldFocused)
                .padding(12)
                .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.appPrimary.opacity(0.28), lineWidth: 1)
                }
                .accessibilityIdentifier("LogbookNotesTextField")

                HStack(spacing: 10) {
                    Button("Abbrechen") {
                        isNotesFieldFocused = false
                        isEditingNotes = false
                        notesDraft = record.notes
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Button("Speichern") {
                        if onSaveNotes(notesDraft) {
                            isNotesFieldFocused = false
                            isEditingNotes = false
                        } else {
                            notesSaveError = true
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.appPrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityIdentifier("LogbookSaveNotesButton")
                }
            }
        }
        .padding(15)
        .background(Color.fieldBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .id("notesPanel")
    }

    private var waypointSnapshotPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("WEGPUNKTVERLAUF", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                .font(.system(size: 10, weight: .heavy))
                .foregroundStyle(Color.secondary)
            ForEach(waypointSnapshots, id: \.order) { snap in
                HStack(alignment: .top, spacing: 8) {
                    Text("\(snap.order).")
                        .font(.system(size: 12, weight: .heavy, design: .monospaced))
                        .foregroundStyle(Color.appPrimary)
                        .frame(width: 22, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(snap.name)
                            .font(.system(size: 13, weight: .bold))
                        HStack(spacing: 8) {
                            Text(Self.timeOnly.string(from: snap.arrivalAt) + " Uhr")
                            if let hw = snap.highWaterAt {
                                Text("HW \(Self.timeOnly.string(from: hw))")
                            }
                            if let dist = snap.legDistanceNm {
                                Text(String(format: "%.1f nm", dist))
                            }
                            if let course = snap.courseDegrees {
                                Text(String(format: "%.0f°", course.rounded()))
                            }
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.secondary)
                    }
                    Spacer()
                    if let wuk = snap.clearanceUnderKeelMeters {
                        Text(String(format: "WuK %.2f m", wuk))
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(wuk >= 0 ? Color.green : Color.red)
                    }
                }
                if snap.order != waypointSnapshots.last?.order {
                    Divider()
                }
            }
        }
        .padding(15)
        .background(Color.fieldBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func metric(_ title: String, value: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(title.uppercased()).font(.system(size: 9, weight: .heavy)).foregroundStyle(Color.secondary)
            Text(value).font(.system(size: 20, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
        .padding(14)
        .background(Color.fieldBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func textPanel(_ title: String, value: String, fallback: String, icon: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 38, height: 38)
                .background(tint.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 5) {
                Text(title.uppercased()).font(.system(size: 10, weight: .heavy)).foregroundStyle(Color.secondary)
                Text(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallback : value)
                    .font(.system(size: 14, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(15)
        .background(Color.fieldBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var distanceText: String {
        String(format: "%.1f nm", record.isActualVoyage && record.actualDistanceNM > 0 ? record.actualDistanceNM : record.distanceNM)
    }
    private var durationText: String {
        let seconds = record.isActualVoyage && record.voyageDurationSeconds > 0
            ? record.voyageDurationSeconds
            : record.arrivalAt.timeIntervalSince(record.departureAt)
        let minutes = max(0, Int(seconds / 60))
        return "\(minutes / 60)h \(minutes % 60)m"
    }
    private func metres(_ value: Double) -> String { value > 0 ? String(format: "%.2f m", value) : "–" }
    private func knots(_ value: Double) -> String { value > 0 ? String(format: "%.1f kn", value) : "–" }

    private static let dateTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = AppDateFormatters.germanLocale
        formatter.timeZone = AppDateFormatters.berlinTimeZone
        formatter.dateFormat = "dd.MM. · HH:mm"
        return formatter
    }()

    private static let timeOnly: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = AppDateFormatters.germanLocale
        formatter.timeZone = AppDateFormatters.berlinTimeZone
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}

private struct LogbookRouteGraphic: View {
    let start: String
    let destination: String

    var body: some View {
        HStack(spacing: 10) {
            endpoint(start.isEmpty ? "Start" : start, icon: "mappin.circle.fill", isLeading: true)
            HStack(spacing: 0) {
                Rectangle().fill(Color.appPrimary.opacity(0.32)).frame(height: 2)
                Image(systemName: "sailboat.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Color.appPrimary)
                    .padding(7)
                    .background(Color.appPrimary.opacity(0.12), in: Circle())
                Rectangle().fill(Color.appPrimary.opacity(0.32)).frame(height: 2)
            }
            endpoint(destination.isEmpty ? "Ziel" : destination, icon: "flag.checkered.circle.fill", isLeading: false)
        }
    }

    private func endpoint(_ label: String, icon: String, isLeading: Bool) -> some View {
        VStack(alignment: isLeading ? .leading : .trailing, spacing: 4) {
            Image(systemName: icon).foregroundStyle(Color.appPrimary)
            Text(label).font(.system(size: 12, weight: .heavy)).lineLimit(2).minimumScaleFactor(0.7)
        }
        .frame(width: 92, alignment: isLeading ? .leading : .trailing)
    }
}

private struct LogbookBreadcrumbPoint: Decodable {
    let lat: Double
    let lon: Double
    let ts: Double

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }

    static func decode(_ json: String) -> [LogbookBreadcrumbPoint] {
        guard let data = json.data(using: .utf8),
              let points = try? JSONDecoder().decode([LogbookBreadcrumbPoint].self, from: data) else { return [] }
        return points.filter { CLLocationCoordinate2DIsValid($0.coordinate) }
    }
}

private struct LogbookTrackMap: View {
    let points: [LogbookBreadcrumbPoint]
    private var coordinates: [CLLocationCoordinate2D] { points.map(\.coordinate) }

    var body: some View {
        Map(initialPosition: .region(region), interactionModes: [.pan, .zoom]) {
            if coordinates.count > 1 {
                MapPolyline(coordinates: coordinates)
                    .stroke(Color.appPrimary, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
            if let first = coordinates.first { Marker("Start", systemImage: "mappin", coordinate: first).tint(Color.green) }
            if let last = coordinates.last { Marker("Ziel", systemImage: "flag.checkered", coordinate: last).tint(Color.appPrimary) }
        }
        .mapStyle(.standard(elevation: .flat))
        .overlay(alignment: .topLeading) {
            Label("GPS-VERLAUF", systemImage: "location.fill.viewfinder")
                .font(.system(size: 10, weight: .heavy))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(10)
        }
    }

    private var region: MKCoordinateRegion {
        guard let first = coordinates.first else {
            return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 53.7, longitude: 7.4), span: MKCoordinateSpan(latitudeDelta: 0.5, longitudeDelta: 0.5))
        }
        let latitudes = coordinates.map(\.latitude)
        let longitudes = coordinates.map(\.longitude)
        let minLat = latitudes.min() ?? first.latitude
        let maxLat = latitudes.max() ?? first.latitude
        let minLon = longitudes.min() ?? first.longitude
        let maxLon = longitudes.max() ?? first.longitude
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2),
            span: MKCoordinateSpan(latitudeDelta: max(0.02, (maxLat - minLat) * 1.35), longitudeDelta: max(0.02, (maxLon - minLon) * 1.35))
        )
    }
}

enum ToernPDFExporter {
    static func export(record: CalculationRecord) throws -> URL {
        let fileName = "Toern-\(Self.slug(Self.routeText(record)))-\(Self.fileDate.string(from: record.createdAt)).pdf"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let renderer = UIGraphicsPDFRenderer(bounds: page)

        try renderer.writePDF(to: url) { context in
            context.beginPage()
            guard let cg = UIGraphicsGetCurrentContext() else { return }

            drawLogbookPage(record: record, page: page, cg: cg)
        }

        return url
    }

    static func exportBlankTemplate() throws -> URL {
        let fileName = "TideNode-Leerer-Toernverlauf-\(Self.fileDate.string(from: Date())).pdf"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let renderer = UIGraphicsPDFRenderer(bounds: page)

        try renderer.writePDF(to: url) { context in
            context.beginPage()
            guard let cg = UIGraphicsGetCurrentContext() else { return }
            drawBlankLogbookPage(page: page, cg: cg)
        }

        return url
    }

    private static func drawLogbookPage(record: CalculationRecord, page: CGRect, cg: CGContext) {
        let margin: CGFloat = 36
        let width = page.width - margin * 2
        let blue = UIColor.appPrimary
        let line = UIColor(hex: 0xB9C1CE)
        let light = UIColor(hex: 0xF6F8FC)
        var y: CGFloat = 34

        draw("Schiffstagebuch (Törnverlauf)", at: CGPoint(x: margin, y: y), font: .italicSystemFont(ofSize: 24), color: .black)
        draw("Datum: \(displayDate.string(from: record.departureAt))", at: CGPoint(x: page.width - margin - 128, y: y + 8), font: .boldSystemFont(ofSize: 12), color: .black)
        y += 42

        let fieldH: CGFloat = 34
        drawCell("Törn von/nach:", value: routeText(record), rect: CGRect(x: margin, y: y, width: width * 0.62, height: fieldH), line: line, fill: light)
        drawCell("Startzeit:", value: displayTime.string(from: record.departureAt), rect: CGRect(x: margin + width * 0.62, y: y, width: width * 0.19, height: fieldH), line: line, fill: .white)
        drawCell("Ankunft:", value: displayTime.string(from: record.arrivalAt), rect: CGRect(x: margin + width * 0.81, y: y, width: width * 0.19, height: fieldH), line: line, fill: .white)
        y += fieldH

        drawCell("Schiffsführer:", value: skipperName(from: record.crewSummary), rect: CGRect(x: margin, y: y, width: width * 0.38, height: fieldH), line: line, fill: .white)
        drawCell("Crew:", value: crewWithoutSkipper(from: record.crewSummary), rect: CGRect(x: margin + width * 0.38, y: y, width: width * 0.42, height: fieldH), line: line, fill: .white)
        drawCell("Zeitzone:", value: timeZoneLabel(for: record.departureAt), rect: CGRect(x: margin + width * 0.80, y: y, width: width * 0.20, height: fieldH), line: line, fill: .white)
        y += fieldH

        drawCell("Wetter / Wind:", value: emptyFallback(record.weatherSummary, "–"), rect: CGRect(x: margin, y: y, width: width * 0.38, height: 48), line: line, fill: .white, valueFont: .systemFont(ofSize: 9.5))
        drawCell("Gezeiten:", value: tideSummaryText(record), rect: CGRect(x: margin + width * 0.38, y: y, width: width * 0.42, height: 48), line: line, fill: .white, valueFont: .systemFont(ofSize: 9.5))
        drawCell("Betriebsstd.:", value: "bei Abfahrt:", rect: CGRect(x: margin + width * 0.80, y: y, width: width * 0.20, height: 48), line: line, fill: .white, valueFont: .systemFont(ofSize: 9.5))
        y += 48

        drawCell("Wasserst.-Vorhers. (+/- m)", value: waterLevelText(record.waterLevelCorrectionMeters), rect: CGRect(x: margin, y: y, width: width * 0.26, height: 36), line: line, fill: .white)
        drawCell("Tiefgang d. Bootes (m)", value: draftText(record.boatDraftMeters), rect: CGRect(x: margin + width * 0.26, y: y, width: width * 0.24, height: 36), line: line, fill: .white)
        drawCell("Wassertiefe WT", value: waterDepthText(record), rect: CGRect(x: margin + width * 0.50, y: y, width: width * 0.25, height: 36), line: line, fill: .white)
        drawCell("UKC", value: ukcText(record), rect: CGRect(x: margin + width * 0.75, y: y, width: width * 0.25, height: 36), line: line, fill: .white)
        y += 50

        drawSectionTitle("Checkliste vor Abfahrt", at: CGPoint(x: margin, y: y), color: blue)
        y += 24
        drawChecklist(origin: CGPoint(x: margin, y: y), width: width, line: line)
        y += 148

        drawSectionTitle("Törnverlauf", at: CGPoint(x: margin + width * 0.36, y: y - 2), color: blue)
        draw("Distanz: \(germanDecimal(voyageDistance(record), digits: 1)) nm", at: CGPoint(x: margin, y: y + 2), font: .boldSystemFont(ofSize: 11.5), color: .black)
        drawRightAlignedFitted(
            "Status: \(record.status)",
            in: CGRect(x: margin + width * 0.56, y: y + 2, width: width * 0.44, height: 18),
            maxFontSize: 11.5,
            minFontSize: 8.5,
            color: .black
        )
        y += 24
        drawRouteTable(record: record, origin: CGPoint(x: margin, y: y), width: width, line: line)
        y += 190

        drawSectionTitle("Ereignisse / Notizen", at: CGPoint(x: margin, y: y), color: blue)
        y += 22
        let notesRect = CGRect(x: margin, y: y, width: width, height: 130)
        stroke(notesRect, color: line, cg: cg)
        drawRuledLines(in: notesRect, every: 26, color: line, cg: cg)
        drawMultiline(emptyFallback(record.notes, ""), rect: notesRect.insetBy(dx: 10, dy: 9), font: .italicSystemFont(ofSize: 13), color: .darkGray)
        y += 146

        drawSignatureLine(label: "Datum", rect: CGRect(x: margin + width * 0.12, y: y + 48, width: width * 0.24, height: 24), line: line, cg: cg)
        drawSignatureLine(label: "Unterschrift Schiffsführer", rect: CGRect(x: margin + width * 0.50, y: y + 48, width: width * 0.38, height: 24), line: line, cg: cg)
    }

    private static func drawBlankLogbookPage(page: CGRect, cg: CGContext) {
        let margin: CGFloat = 36
        let width = page.width - margin * 2
        let blue = UIColor.appPrimary
        let line = UIColor(hex: 0xB9C1CE)
        let light = UIColor(hex: 0xF6F8FC)
        var y: CGFloat = 34

        draw("Schiffstagebuch (Törnverlauf)", at: CGPoint(x: margin, y: y), font: .italicSystemFont(ofSize: 24), color: .black)
        draw("Datum:", at: CGPoint(x: page.width - margin - 92, y: y + 8), font: .boldSystemFont(ofSize: 12), color: .black)
        y += 42

        let fieldH: CGFloat = 34
        drawCell("Törn von/nach:", value: "", rect: CGRect(x: margin, y: y, width: width * 0.62, height: fieldH), line: line, fill: light)
        drawCell("Startzeit:", value: "", rect: CGRect(x: margin + width * 0.62, y: y, width: width * 0.19, height: fieldH), line: line, fill: .white)
        drawCell("Ankunft:", value: "", rect: CGRect(x: margin + width * 0.81, y: y, width: width * 0.19, height: fieldH), line: line, fill: .white)
        y += fieldH

        drawCell("Schiffsführer:", value: "", rect: CGRect(x: margin, y: y, width: width * 0.38, height: fieldH), line: line, fill: .white)
        drawCell("Crew:", value: "", rect: CGRect(x: margin + width * 0.38, y: y, width: width * 0.42, height: fieldH), line: line, fill: .white)
        drawCell("Zeitzone:", value: "", rect: CGRect(x: margin + width * 0.80, y: y, width: width * 0.20, height: fieldH), line: line, fill: .white)
        y += fieldH

        drawCell("Wetter / Wind:", value: "", rect: CGRect(x: margin, y: y, width: width * 0.38, height: 48), line: line, fill: .white)
        drawCell("Gezeiten:", value: "", rect: CGRect(x: margin + width * 0.38, y: y, width: width * 0.42, height: 48), line: line, fill: .white)
        drawCell("Betriebsstd.:", value: "", rect: CGRect(x: margin + width * 0.80, y: y, width: width * 0.20, height: 48), line: line, fill: .white)
        y += 48

        drawCell("Wasserst.-Vorhers. (+/- m)", value: "", rect: CGRect(x: margin, y: y, width: width * 0.26, height: 36), line: line, fill: .white)
        drawCell("Tiefgang d. Bootes (m)", value: "", rect: CGRect(x: margin + width * 0.26, y: y, width: width * 0.24, height: 36), line: line, fill: .white)
        drawCell("Wassertiefe WT", value: "", rect: CGRect(x: margin + width * 0.50, y: y, width: width * 0.25, height: 36), line: line, fill: .white)
        drawCell("UKC", value: "", rect: CGRect(x: margin + width * 0.75, y: y, width: width * 0.25, height: 36), line: line, fill: .white)
        y += 50

        drawSectionTitle("Checkliste vor Abfahrt", at: CGPoint(x: margin, y: y), color: blue)
        y += 24
        drawChecklist(origin: CGPoint(x: margin, y: y), width: width, line: line)
        y += 148

        drawSectionTitle("Törnverlauf", at: CGPoint(x: margin + width * 0.40, y: y - 2), color: blue)
        draw("Distanz:", at: CGPoint(x: margin, y: y + 2), font: .boldSystemFont(ofSize: 12), color: .black)
        draw("Status:", at: CGPoint(x: margin + width * 0.74, y: y + 2), font: .boldSystemFont(ofSize: 12), color: .black)
        y += 24
        drawBlankRouteTable(origin: CGPoint(x: margin, y: y), width: width, line: line)
        y += 190

        drawSectionTitle("Ereignisse / Notizen", at: CGPoint(x: margin, y: y), color: blue)
        y += 22
        let notesRect = CGRect(x: margin, y: y, width: width, height: 130)
        stroke(notesRect, color: line, cg: cg)
        drawRuledLines(in: notesRect, every: 26, color: line, cg: cg)
        y += 146

        drawSignatureLine(label: "Datum", rect: CGRect(x: margin + width * 0.12, y: y + 48, width: width * 0.24, height: 24), line: line, cg: cg)
        drawSignatureLine(label: "Unterschrift Schiffsführer", rect: CGRect(x: margin + width * 0.50, y: y + 48, width: width * 0.38, height: 24), line: line, cg: cg)
    }

    private static func drawChecklist(origin: CGPoint, width: CGFloat, line: UIColor) {
        let columns = [
            ["Einweisung der Crew", "Sicherheitsmittel", "Revierkunde", "Lagemeldung", "UKW-Funkgerät", "Handy geladen?"],
            ["Kraftstoff", "Ölstand", "Seeventil", "Beleuchtung", "Signalhorn", "Scheibenwischer"],
            ["Ankerfunktion", "Leinen klar", "Navigation geprüft", "Wetter geprüft", "Crew an Bord", "Logbuch bereit"]
        ]
        let colW = width / 3
        let rowH: CGFloat = 20

        for (columnIndex, items) in columns.enumerated() {
            let x = origin.x + CGFloat(columnIndex) * colW
            for (rowIndex, item) in items.enumerated() {
                let rect = CGRect(x: x, y: origin.y + CGFloat(rowIndex) * rowH, width: colW, height: rowH)
                stroke(rect, color: line)
                drawCheckbox(at: CGPoint(x: rect.minX + 8, y: rect.minY + 5))
                draw(item, at: CGPoint(x: rect.minX + 28, y: rect.minY + 4), font: .systemFont(ofSize: 10), color: .black)
            }
        }
    }

    private static func drawRouteTable(record: CalculationRecord, origin: CGPoint, width: CGFloat, line: UIColor) {
        let headers = ["Wegpunkte (WP)", "Nr.", "WuK", "UKW", "Entf. nm", "Kurs", "Geschw. kn", "Uhrz. am WP", "Fahrzeit"]
        let ratios: [CGFloat] = [0.26, 0.06, 0.07, 0.07, 0.10, 0.10, 0.13, 0.12, 0.09]
        let headerH: CGFloat = 30
        var x = origin.x

        for (index, header) in headers.enumerated() {
            let colW = width * ratios[index]
            drawCell(header, value: "", rect: CGRect(x: x, y: origin.y, width: colW, height: headerH), line: line, fill: UIColor(hex: 0xF6F8FC), valueFont: .boldSystemFont(ofSize: 9))
            x += colW
        }

        let snapshots = LogbookWaypointSnapshot.decode(record.waypointSnapshotJSON)
        let totalDist = germanDecimal(voyageDistance(record), digits: 1)
        let avgSpeed = averageSpeedText(record, snapshots: snapshots)
        var rows: [[String]] = []

        if !snapshots.isEmpty {
            for snap in snapshots {
                let wukText = snap.clearanceUnderKeelMeters.map { germanDecimal($0, digits: 2) } ?? ""
                let distText = snap.legDistanceNm.map { germanDecimal($0, digits: 1) } ?? ""
                let courseText = snap.courseDegrees.map { String(format: "%.0f°", $0.rounded()) } ?? ""
                let speedText = snap.speedOverGroundKnots.map { germanDecimal($0, digits: 1) } ?? ""
                let durText = snap.legDurationSeconds.map(formatDuration) ?? ""
                rows.append([
                    snap.name,
                    "\(snap.order)",
                    wukText,
                    "",
                    distText,
                    courseText,
                    speedText,
                    displayTime.string(from: snap.arrivalAt),
                    durText
                ])
            }
        } else {
            let fallbackWuK = (record.wt > 0 || record.wuk != 0) ? germanDecimal(record.wuk, digits: 2) : ""
            rows.append([record.startName, "1", "", "", "", "", "", displayTime.string(from: record.departureAt), ""])
            rows.append([record.destinationName, "2", fallbackWuK, "", totalDist, "", avgSpeed, displayTime.string(from: record.arrivalAt), travelDuration(record)])
        }

        rows.append(["Gesamt (kumuliert)", "", "", "", totalDist, "", avgSpeed, "", travelDuration(record)])

        // Zeilenhöhe dynamisch innerhalb der bestehenden Tabellenfläche (150 pt) halten,
        // damit auch längere Mehrstopp-Törns strikt auf der einen A4-Seite bleiben.
        let bodyMaxHeight: CGFloat = 150
        let rowH: CGFloat = rows.count <= 5 ? 30 : max(15, floor(bodyMaxHeight / CGFloat(rows.count)))
        let cellFont: UIFont = rows.count <= 5 ? .systemFont(ofSize: 9) : (rows.count <= 7 ? .systemFont(ofSize: 8) : .systemFont(ofSize: 7.2))
        let totalFont: UIFont = rows.count <= 5 ? .boldSystemFont(ofSize: 9) : .boldSystemFont(ofSize: 7.5)

        for (rowIndex, row) in rows.enumerated() {
            let isTotal = rowIndex == rows.count - 1
            x = origin.x
            for (columnIndex, value) in row.enumerated() {
                let colW = width * ratios[columnIndex]
                drawCell(
                    "",
                    value: value,
                    rect: CGRect(x: x, y: origin.y + headerH + CGFloat(rowIndex) * rowH, width: colW, height: rowH),
                    line: line,
                    fill: isTotal ? UIColor(hex: 0xF6F8FC) : .white,
                    valueFont: isTotal ? totalFont : cellFont
                )
                x += colW
            }
        }
    }

    private static func drawBlankRouteTable(origin: CGPoint, width: CGFloat, line: UIColor) {
        let headers = ["Wegpunkte (WP)", "Nr.", "WuK", "UKW", "Entf. nm", "Kurs", "Geschw. kn", "Uhrz. am WP", "Fahrzeit"]
        let ratios: [CGFloat] = [0.26, 0.06, 0.07, 0.07, 0.10, 0.10, 0.13, 0.12, 0.09]
        let headerH: CGFloat = 30
        let rowH: CGFloat = 30
        var x = origin.x

        for (index, header) in headers.enumerated() {
            let colW = width * ratios[index]
            drawCell(header, value: "", rect: CGRect(x: x, y: origin.y, width: colW, height: headerH), line: line, fill: UIColor(hex: 0xF6F8FC), valueFont: .boldSystemFont(ofSize: 9))
            x += colW
        }

        for rowIndex in 0..<5 {
            x = origin.x
            for columnIndex in headers.indices {
                let colW = width * ratios[columnIndex]
                drawCell("", value: "", rect: CGRect(x: x, y: origin.y + headerH + CGFloat(rowIndex) * rowH, width: colW, height: rowH), line: line, fill: .white, valueFont: .systemFont(ofSize: 9))
                x += colW
            }
        }
    }

    private static func drawCell(_ title: String, value: String, rect: CGRect, line: UIColor, fill: UIColor, valueFont: UIFont = .systemFont(ofSize: 11)) {
        fill.setFill()
        UIRectFill(rect)
        stroke(rect, color: line)
        if !title.isEmpty {
            draw(title, at: CGPoint(x: rect.minX + 5, y: rect.minY + 4), font: .boldSystemFont(ofSize: 8.5), color: .black)
        }
        if !value.isEmpty {
            let topLimit: CGFloat = title.isEmpty ? 2 : 16
            let maxWidth = max(0, rect.width - 8)
            let maxHeight = max(8, rect.height - topLimit - 2)
            let fittedFont = fitFont(for: value, starting: valueFont, inWidth: maxWidth, maxHeight: maxHeight)
            let measured = measureMultiline(value, width: maxWidth, font: fittedFont)
            let topInset: CGFloat = title.isEmpty
                ? max(2, (rect.height - min(measured, maxHeight)) / 2)
                : topLimit
            drawMultiline(
                value,
                rect: CGRect(x: rect.minX + 4, y: rect.minY + topInset, width: maxWidth, height: maxHeight),
                font: fittedFont,
                color: .darkGray
            )
        }
    }

    private static func fitFont(for text: String, starting font: UIFont, inWidth width: CGFloat, maxHeight: CGFloat) -> UIFont {
        guard width > 0, maxHeight > 0 else { return font }
        let isBold = font.fontDescriptor.symbolicTraits.contains(.traitBold)
        var size = font.pointSize
        while size > 6.5 {
            let candidate: UIFont = isBold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size)
            if measureMultiline(text, width: width, font: candidate) <= maxHeight + 0.5 {
                return candidate
            }
            size -= 0.5
        }
        return isBold ? .boldSystemFont(ofSize: 6.5) : .systemFont(ofSize: 6.5)
    }

    private static func measureMultiline(_ text: String, width: CGFloat, font: UIFont) -> CGFloat {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 1.2
        paragraph.lineBreakMode = .byWordWrapping
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: paragraph]
        let rect = text.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes,
            context: nil
        )
        return ceil(rect.height)
    }

    private static func drawSignatureLine(label: String, rect: CGRect, line: UIColor, cg: CGContext) {
        cg.setStrokeColor(line.cgColor)
        cg.setLineWidth(1)
        cg.move(to: CGPoint(x: rect.minX, y: rect.minY))
        cg.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        cg.strokePath()
        draw("(\(label))", at: CGPoint(x: rect.minX + 8, y: rect.minY + 8), font: .systemFont(ofSize: 10), color: .darkGray)
    }

    private static func drawRuledLines(in rect: CGRect, every spacing: CGFloat, color: UIColor, cg: CGContext) {
        cg.setStrokeColor(color.cgColor)
        cg.setLineWidth(0.6)
        var y = rect.minY + spacing
        while y < rect.maxY {
            cg.move(to: CGPoint(x: rect.minX, y: y))
            cg.addLine(to: CGPoint(x: rect.maxX, y: y))
            y += spacing
        }
        cg.strokePath()
    }

    private static func drawCheckbox(at point: CGPoint) {
        let rect = CGRect(x: point.x, y: point.y, width: 10, height: 10)
        UIColor(hex: 0xB9C1CE).setStroke()
        UIRectFrame(rect)
    }

    private static func drawSectionTitle(_ title: String, at point: CGPoint, color: UIColor) {
        draw(title, at: point, font: .boldSystemFont(ofSize: 16), color: color)
    }

    private static func stroke(_ rect: CGRect, color: UIColor, cg: CGContext? = UIGraphicsGetCurrentContext()) {
        guard let cg else { return }
        cg.setStrokeColor(color.cgColor)
        cg.setLineWidth(0.8)
        cg.stroke(rect)
    }

    private static func draw(_ text: String, at point: CGPoint, font: UIFont, color: UIColor) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        text.draw(at: point, withAttributes: attributes)
    }

    private static func drawRightAlignedFitted(
        _ text: String,
        in rect: CGRect,
        maxFontSize: CGFloat,
        minFontSize: CGFloat,
        color: UIColor
    ) {
        var size = maxFontSize
        var font = UIFont.boldSystemFont(ofSize: size)
        while size > minFontSize, (text as NSString).size(withAttributes: [.font: font]).width > rect.width {
            size -= 0.5
            font = UIFont.boldSystemFont(ofSize: size)
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .right
        paragraph.lineBreakMode = .byTruncatingTail
        let textHeight = font.lineHeight
        let drawRect = CGRect(
            x: rect.minX,
            y: rect.minY + max(0, (maxFontSize - size) * 0.5),
            width: rect.width,
            height: max(textHeight, rect.height)
        )
        (text as NSString).draw(
            with: drawRect,
            options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
            attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph],
            context: nil
        )
    }

    @discardableResult
    private static func drawMultiline(_ text: String, rect: CGRect, font: UIFont, color: UIColor) -> CGFloat {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 1.2
        paragraph.lineBreakMode = .byWordWrapping
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
        let bounding = text.boundingRect(with: rect.size, options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine], attributes: attributes, context: nil)
        text.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine], attributes: attributes, context: nil)
        return ceil(bounding.height)
    }

    private static func routeText(_ record: CalculationRecord) -> String {
        "\(record.startName) → \(record.destinationName)"
    }

    private static func emptyFallback(_ value: String, _ fallback: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallback : value
    }

    private static func skipperName(from crew: String) -> String {
        crew.split(separator: ",").first { $0.contains("(Skipper)") }
            .map { String($0).components(separatedBy: " (").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" } ?? ""
    }

    private static func crewWithoutSkipper(from crew: String) -> String {
        let entries = crew
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.contains("(Skipper)") }
        if !entries.isEmpty {
            return entries.joined(separator: ", ")
        }
        return crew.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "–" : "Einhand / Skipper"
    }

    private static func timeZoneLabel(for date: Date) -> String {
        let hours = AppDateFormatters.berlinTimeZone.secondsFromGMT(for: date) / 3_600
        let abbr = hours >= 2 ? "MESZ" : "MEZ"
        return "UTC +\(hours) Std. (\(abbr))"
    }

    private static func tideSummaryText(_ record: CalculationRecord) -> String {
        var parts: [String] = []
        let base = record.tideSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !base.isEmpty {
            parts.append(base)
        } else {
            let snapshots = LogbookWaypointSnapshot.decode(record.waypointSnapshotJSON)
            if let snap = snapshots.first(where: { $0.highWaterAt != nil }), let hw = snap.highWaterAt {
                let station = snap.tidalReferenceStation ?? snap.name
                parts.append("HW \(station) \(displayTime.string(from: hw)) Uhr")
            }
        }
        let phase = record.tidalPhaseLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !phase.isEmpty, !parts.joined(separator: " ").localizedCaseInsensitiveContains(phase) {
            parts.append(phase)
        }
        return parts.isEmpty ? "–" : parts.joined(separator: "\n")
    }

    private static func waterLevelText(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "" }
        if abs(value) < 0.005 { return "±0,00 m" }
        let sign = value > 0 ? "+" : "-"
        return "\(sign)\(germanDecimal(abs(value), digits: 2)) m"
    }

    private static func draftText(_ value: Double) -> String {
        guard value.isFinite, value > 0 else { return "" }
        return "\(germanDecimal(value, digits: 2)) m"
    }

    private static func waterDepthText(_ record: CalculationRecord) -> String {
        guard record.wt.isFinite, record.wt > 0 else { return "–" }
        return "\(germanDecimal(record.wt, digits: 2)) m"
    }

    private static func ukcText(_ record: CalculationRecord) -> String {
        let hasValue = record.wt > 0 || record.wuk != 0 || !record.waypointSnapshotJSON.isEmpty
        guard hasValue, record.wuk.isFinite else { return "–" }
        return "\(germanDecimal(record.wuk, digits: 2)) m"
    }

    private static func averageSpeedText(_ record: CalculationRecord, snapshots: [LogbookWaypointSnapshot]) -> String {
        if record.isActualVoyage, record.averageSOGKnots > 0 {
            return germanDecimal(record.averageSOGKnots, digits: 1)
        }
        let durationSeconds = record.arrivalAt.timeIntervalSince(record.departureAt)
        let dist = voyageDistance(record)
        if durationSeconds > 60, dist > 0 {
            return germanDecimal(dist / (durationSeconds / 3_600), digits: 1)
        }
        let sogs = snapshots.compactMap(\.speedOverGroundKnots).filter { $0 > 0 }
        guard !sogs.isEmpty else { return "" }
        return germanDecimal(sogs.reduce(0, +) / Double(sogs.count), digits: 1)
    }

    private static func germanDecimal(_ value: Double, digits: Int) -> String {
        String(format: "%.\(digits)f", value).replacingOccurrences(of: ".", with: ",")
    }

    private static func formatDuration(_ seconds: TimeInterval) -> String {
        let minutes = max(Int((seconds / 60).rounded()), 0)
        return "\(minutes / 60)h \(minutes % 60)m"
    }

    private static func travelDuration(_ record: CalculationRecord) -> String {
        let duration = record.isActualVoyage && record.voyageDurationSeconds > 0
            ? record.voyageDurationSeconds
            : record.arrivalAt.timeIntervalSince(record.departureAt)
        return formatDuration(duration)
    }

    private static func voyageDistance(_ record: CalculationRecord) -> Double {
        record.isActualVoyage && record.actualDistanceNM > 0
            ? record.actualDistanceNM
            : record.distanceNM
    }

    private static func slug(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics
        return value.unicodeScalars.map { allowed.contains($0) ? String($0) : "-" }.joined()
            .replacingOccurrences(of: "--", with: "-")
    }

    private static let fileDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = AppDateFormatters.germanLocale
        formatter.timeZone = AppDateFormatters.berlinTimeZone
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return formatter
    }()

    private static let displayDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = AppDateFormatters.germanLocale
        formatter.timeZone = AppDateFormatters.berlinTimeZone
        formatter.dateFormat = "dd.MM.yyyy"
        return formatter
    }()

    private static let displayTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = AppDateFormatters.germanLocale
        formatter.timeZone = AppDateFormatters.berlinTimeZone
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}

struct LogbookEntryDraft {
    var routeTitle: String
    var startName: String
    var destinationName: String
    var departureAt: Date
    var arrivalAt: Date
    var distanceNM: Double
    var status: String
    var fmw: Double
    var wt: Double
    var wuk: Double
    var weatherSummary: String
    var tideSummary: String
    var crewSummary: String
    var notes: String

    init(record: CalculationRecord? = nil) {
        let now = Date()
        routeTitle = record?.routeTitle ?? "Manueller Törn"
        startName = record?.startName ?? ""
        destinationName = record?.destinationName ?? ""
        departureAt = record?.departureAt ?? now
        arrivalAt = record?.arrivalAt ?? now.addingTimeInterval(3600)
        distanceNM = record?.distanceNM ?? 0
        status = record?.status ?? "Entwurf"
        fmw = record?.fmw ?? 0
        wt = record?.wt ?? 0
        wuk = record?.wuk ?? 0
        weatherSummary = record?.weatherSummary ?? ""
        tideSummary = record?.tideSummary ?? ""
        crewSummary = record?.crewSummary ?? ""
        notes = record?.notes ?? ""
    }

    var isValid: Bool {
        !startName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !destinationName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && arrivalAt >= departureAt
            && distanceNM >= 0 && fmw >= 0 && wt >= 0 && wuk >= 0
    }
}
