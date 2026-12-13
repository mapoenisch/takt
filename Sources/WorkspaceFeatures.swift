import Foundation

extension PlannerStore {
    func changeMemory(_ mutate: (inout WorkspaceMemory) -> Void) {
        update { workspace in
            var memory = workspace.memoryState
            mutate(&memory)
            workspace.workspaceMemory = memory
        }
    }

    func changeCalendar(_ mutate: (inout CalendarPreferences) -> Void) {
        update { workspace in
            var preferences = workspace.calendarOptions
            mutate(&preferences)
            preferences.customDays = min(14, max(2, preferences.customDays))
            preferences.startHour = min(23, max(0, preferences.startHour))
            workspace.calendarPreferences = preferences
        }
    }

    func saveCalendar(_ layer: CalendarLayer) {
        update { workspace in
            var layers = workspace.calendarLayers
            if let index = layers.firstIndex(where: { $0.id == layer.id }) { layers[index] = layer }
            else { layers.append(layer) }
            workspace.storedCalendarLayers = layers
        }
    }

    func setLayerVisible(_ id: UUID, _ visible: Bool) {
        guard var layer = current.calendarLayers.first(where: { $0.id == id }) else { return }
        layer.visible = visible
        saveCalendar(layer)
    }

    func removeCalendar(_ id: UUID) {
        guard let layer = current.calendarLayers.first(where: { $0.id == id }), !layer.isBuiltIn else { return }
        update { workspace in
            workspace.storedCalendarLayers = workspace.calendarLayers.filter { $0.id != id }
            if layer.kind == .external {
                workspace.entries.removeAll { $0.kind == .appointment && $0.event?.calendarID == id }
            } else {
                for index in workspace.entries.indices where workspace.entries[index].event?.calendarID == id {
                    workspace.entries[index].event?.calendarID = CalendarLayer.mainID
                }
            }
        }
    }

    func importCalendar(_ url: URL, into id: UUID) async -> String {
        guard current.calendarLayers.contains(where: { $0.id == id && $0.acceptsEvents }) else {
            return "Wähle einen eigenen Kalender als Ziel."
        }
        let preferences = current.calendarOptions
        do {
            let transfer = try await Task.detached(priority: .utility) {
                let allowed = url.startAccessingSecurityScopedResource()
                defer { if allowed { url.stopAccessingSecurityScopedResource() } }
                let values = try url.resourceValues(forKeys: [.fileSizeKey])
                guard (values.fileSize ?? 0) <= 20_000_000 else { throw AnalysisProblem.message("Die Kalenderdatei überschreitet 20 MB.") }
                return try CalendarExchange.decode(Data(contentsOf: url), calendarID: id, preferences: preferences)
            }.value
            return mergeCalendar(transfer, layerID: id, replace: false)
        } catch { return error.localizedDescription }
    }

    func exportCalendar(_ id: UUID?, to url: URL) -> String {
        let selected = entries.filter { $0.due != nil && (id == nil || CalendarEngine.layerID(for: $0) == id) }
        let allowed = url.startAccessingSecurityScopedResource()
        defer { if allowed { url.stopAccessingSecurityScopedResource() } }
        do {
            try CalendarExchange.encode(selected, format: url.pathExtension, preferences: current.calendarOptions)
                .write(to: url, options: .atomic)
            return "\(selected.count) Einträge exportiert."
        } catch { return "Export fehlgeschlagen: \(error.localizedDescription)" }
    }

    func refreshCalendar(_ id: UUID) async -> String {
        guard let layer = current.calendarLayers.first(where: { $0.id == id && $0.kind == .external }),
              let link = layer.subscriptionURL else { return "Für diesen Kalender ist kein Abonnement hinterlegt." }
        let canonical = link.hasPrefix("webcal://") ? "https://" + String(link.dropFirst("webcal://".count)) : link
        guard let url = ProjectConnection.safeURL(canonical) else { return "Verwende einen HTTPS- oder WebCal-Link." }
        do {
            var request = URLRequest(url: url, timeoutInterval: 25)
            request.setValue("text/calendar, text/plain;q=0.8", forHTTPHeaderField: "Accept")
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  http.url?.scheme == "https" else { return "Der Kalender konnte über HTTPS nicht geladen werden." }
            var data = Data()
            for try await byte in bytes {
                guard data.count < 20_000_000 else { return "Der Kalender überschreitet 20 MB." }
                data.append(byte)
            }
            guard let layer = current.calendarLayers.first(where: { $0.id == id }), layer.subscriptionURL == link else {
                return "Die Kalenderverknüpfung hat sich geändert. Lade sie erneut."
            }
            let transfer = try CalendarExchange.decode(data, calendarID: id, preferences: current.calendarOptions)
            return mergeCalendar(transfer, layerID: id, replace: true)
        } catch { return "Kalender konnte nicht aktualisiert werden: \(error.localizedDescription)" }
    }

    private func mergeCalendar(_ transfer: CalendarTransfer, layerID: UUID, replace: Bool) -> String {
        guard current.calendarLayers.contains(where: { $0.id == layerID }) else { return "Der Zielkalender wurde entfernt." }
        // Keep the previous subscription snapshot when the provider sent only broken records.
        if replace && transfer.entries.isEmpty && transfer.skipped > 0 { return "Der Kalender enthielt keine lesbaren Einträge." }
        var count = 0
        guard update({ workspace in
            let old = workspace.entries.filter { $0.event?.calendarID == layerID }
            var identifiers = [String: UUID]()
            for entry in old { if let key = entry.event?.externalUID { identifiers[key] = entry.id } }
            if replace { workspace.entries.removeAll { $0.event?.calendarID == layerID } }
            var incoming = Set<String>()
            for var entry in transfer.entries {
                if let key = entry.event?.externalUID {
                    guard incoming.insert(key).inserted else { continue }
                    if let id = identifiers[key] {
                        if !replace { continue }
                        entry.id = id
                    }
                }
                workspace.entries.append(entry)
                count += 1
            }
        }) else { return "Kalendereinträge konnten nicht gespeichert werden." }
        let ignored = transfer.skipped == 0 ? "" : " \(transfer.skipped) ungültige Einträge oder Wiederholungsregeln übersprungen."
        return "\(count) Einträge \(replace ? "aktualisiert" : "importiert")." + ignored
    }

    @discardableResult
    func saveGoal(_ goal: Goal) -> Bool {
        guard Goal.canSetParent(goal.parentID, for: goal.id, in: current.planGoals) else { return false }
        return recorded("Ziel speichern") { workspace in
            var goals = workspace.planGoals
            if let index = goals.firstIndex(where: { $0.id == goal.id }) { goals[index] = goal }
            else { goals.append(goal) }
            workspace.storedGoals = goals
        }
    }

    func removeGoal(_ id: UUID) {
        recorded("Ziel löschen") { workspace in
            let parent = workspace.planGoals.first(where: { $0.id == id })?.parentID
            workspace.storedGoals = workspace.planGoals.filter { $0.id != id }.map {
                var goal = $0
                if goal.parentID == id { goal.parentID = parent }
                return goal
            }
            for index in workspace.entries.indices where workspace.entries[index].goalID == id {
                workspace.entries[index].goalID = parent
            }
            workspace.canvasPositions?.removeValue(forKey: id)
        }
    }

    func removeGoal(_ goal: Goal) { removeGoal(goal.id) }

    @discardableResult
    func setTaskLink(_ link: TaskLink, enabled: Bool) -> Bool {
        let taskIDs = Set(entries.filter { $0.kind == .task }.map(\.id))
        if enabled {
            guard taskIDs.contains(link.predecessor), taskIDs.contains(link.successor),
                  !TaskLink.wouldCreateCycle(link, in: current.links) else { return false }
        }
        return recorded("Abhängigkeit ändern") { workspace in
            var links = workspace.links.filter { $0 != link }
            if enabled { links.append(link) }
            workspace.taskLinks = links
        }
    }

    func setCanvasPosition(_ id: UUID, position: CanvasPoint) {
        guard position.x.isFinite && position.y.isFinite else { return }
        recorded("Knoten verschieben") { workspace in
            var positions = workspace.positions
            positions[id] = position
            workspace.canvasPositions = positions
        }
    }
}
