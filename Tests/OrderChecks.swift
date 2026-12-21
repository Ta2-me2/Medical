import Foundation

/// What doctors ordered and what is due (ROADMAP этап 10b, SPEC F6, F9,
/// DECISIONS п. 18): dates and repeats, results linked to orders, suggestions
/// for confirmed records, the rules of `apply`, and the server's tools.
/// Everything is made up.
func checkOrders() {
    checkOrderStates()
    checkOrderResults()
    checkOrderProposals()
    checkOrderChanges()
    checkOrderServer()
}

private func day(_ text: String) -> DateValue { DateValue(isoText: text)! }
private let today = day("2026-06-15").date

private func orderVisit(_ date: String, title: String = "Consultation", specialty: Specialty? = .cardiology,
                   state: RecordState = .confirmed, person: UUID? = nil, _ orders: [CareOrder]) -> MedicalEvent {
    MedicalEvent(personID: person, state: state, date: day(date), category: .consultation, specialty: specialty,
                 title: title, orders: orders)
}

private func item(_ order: CareOrder, on date: String = "2026-06-01", with others: [MedicalEvent] = []) -> CareItem {
    Archive(events: [orderVisit(date, [order])] + others).careItems(asOf: today).first { $0.id == order.id }!
}

private func checkOrderStates() {
    section("Orders: what is due")

    check("no date: open", item(CareOrder(name: "TSH")).state == .open)
    let late = item(CareOrder(name: "TSH", due: day("2026-06-14")))
    check("the day has passed: overdue", late.state == .overdue && late.timing(asOf: today) == .overdue(.days(1)))
    let now = item(CareOrder(name: "TSH", due: day("2026-06-15")))
    check("on the day itself it is not late", now.state == .scheduled && now.timing(asOf: today) == .today)
    let month = item(CareOrder(name: "TSH", due: day("2026-06")))
    check("a month is due until it ends", month.state == .scheduled && month.timing(asOf: today) == .thisMonth)
    check("and late after it", item(CareOrder(name: "TSH", due: day("2026-05"))).state == .overdue)
    check("a year is due until it ends", item(CareOrder(name: "TSH", due: day("2026"))).state == .scheduled)
    check("in two weeks", item(CareOrder(name: "TSH", due: day("2026-06-29"))).timing(asOf: today) == .ahead(.weeks(2)))

    let yearly = CareOrder(kind: .examination, name: "Echocardiography", everyMonths: 12)
    check("a repeat is counted from the visit at first",
          item(yearly, on: "2025-03-10").due == day("2026-03-10") && item(yearly, on: "2025-03-10").state == .overdue)
    let echo = MedicalEvent(date: day("2026-02-01"), category: .diagnostics, title: "Echocardiography", answers: [yearly.id])
    let repeated = item(yearly, on: "2025-03-10", with: [echo])
    check("then from when it was last done", repeated.due == day("2027-02-01") && repeated.state == .scheduled)
    check("a repeat long overdue never becomes old", !item(yearly, on: "2019-03-10").isOld(asOf: today))

    check("closed by hand: settled", item(CareOrder(name: "TSH", closure: .notNeeded)).state == .settled)

    // Ordered again
    let first = CareOrder(name: "TSH"), second = CareOrder(name: "tsh ")
    var archive = Archive(events: [orderVisit("2024-01-01", [first]), orderVisit("2026-05-01", [second])])
    var items = archive.careItems(asOf: today)
    check("ordered again: only the newer one is open",
          items.first { $0.id == first.id }?.isSuperseded == true && items.first { $0.id == second.id }?.state == .open)
    archive.events[1].state = .draft
    items = archive.careItems(asOf: today)
    check("a draft's order does not retire a checked one", items.first { $0.id == first.id }?.state == .open)
    let gp = CareOrder(kind: .visit, name: "Return visit"), heart = CareOrder(kind: .visit, name: "Return visit")
    let visits = Archive(events: [orderVisit("2026-01-01", specialty: .generalPractice, [gp]), orderVisit("2026-05-01", [heart])])
    check("return visits to different doctors are different orders", visits.careItems(asOf: today).allSatisfy { !$0.isSuperseded })

    // The Summary
    let old = CareOrder(name: "Ferritin"), soon = CareOrder(kind: .visit, name: "Return visit", due: day("2026-07-01"))
    let overdue = CareOrder(name: "Glucose", due: day("2026-05-20")), recent = CareOrder(name: "TSH"), hidden = CareOrder(name: "ALT")
    let plan = CarePlan(archive: Archive(events: [
        orderVisit("2023-01-01", [old]), orderVisit("2026-05-10", [recent, soon, overdue]), orderVisit("2026-05-11", state: .draft, [hidden]),
    ]), now: today)
    check("the Summary: overdue, then dated, then undated", plan.current.map(\.id) == [overdue.id, soon.id, recent.id])
    check("what was asked for over a year ago is set apart, not lost", plan.old.map(\.id) == [old.id])
    let far = CareOrder(name: "Lipids", due: day("2026-12-01"))
    let ahead = CarePlan(archive: Archive(events: [orderVisit("2026-05-10", [far, soon])]), now: today)
    check("what is months away is set apart from what is due", ahead.later.map(\.id) == [far.id] && ahead.current.map(\.id) == [soon.id])
    check("nothing from drafts", !(plan.current + plan.old).contains { $0.id == hidden.id })
    check("no orders, nothing to show", CarePlan(archive: Archive(), now: today).isEmpty)

    // On disk
    let stored = orderVisit("2026-05-10", [CareOrder(kind: .visit, name: "Return visit", originalName: "Явка", due: day("2026-07"), timing: "in July", everyMonths: 6, notes: "n", closure: .done)])
    var saved = Archive(events: [stored, echo], proposals: [OrderProposal(recordID: stored.id, source: .assistant("Claude"), createdAt: Date(timeIntervalSince1970: 1_800_000_000), orders: [yearly], links: [.init(orderID: yearly.id, recordID: echo.id)])])
    saved.giveUnownedToPrimaryPerson()
    let back = try? decoder.decode(Archive.self, from: encoder.encode(saved))
    check("orders, answers and suggestions survive the file",
          back?.events.map(\.orders) == saved.events.map(\.orders) && back?.events.map(\.answers) == saved.events.map(\.answers)
          && back?.proposals == saved.proposals)
    let before = try? decoder.decode(Archive.self, from: Data(#"{"formatVersion":4,"events":[{"title":"Old","date":{"date":"2020-01-01","precision":"day"}}]}"#.utf8))
    check("a file from before orders opens", before?.events.first?.orders == [] && before?.proposals == [])
}

private func checkOrderResults() {
    section("Orders: results")

    let owner = Person(fullName: "John Appleseed"), child = Person(fullName: "Lily Appleseed")
    let tsh = CareOrder(name: "TSH"), elbow = CareOrder(kind: .examination, name: "Elbow X-ray")
    let shoulder = CareOrder(kind: .examination, name: "Shoulder MRI"), heart = CareOrder(kind: .referral, name: "Cardiologist")
    let back = CareOrder(kind: .visit, name: "Return visit")
    let ordered = orderVisit("2024-03-01", specialty: .generalPractice, person: owner.id, [tsh, elbow, shoulder, heart, back])
    let blood = MedicalEvent(personID: owner.id, date: day("2024-03-05"), category: .laboratory, title: "Hormones",
                             observations: [LabObservation(name: "Thyroid-stimulating hormone (TSH)", value: "2.1")])
    let earlier = MedicalEvent(personID: owner.id, date: day("2024-02-05"), category: .laboratory, title: "TSH")
    let childs = MedicalEvent(personID: child.id, date: day("2024-03-06"), category: .laboratory, title: "TSH")
    let xray = MedicalEvent(personID: owner.id, date: day("2024-03-07"), category: .imaging, title: "Right elbow X-ray")
    let hip = MedicalEvent(personID: owner.id, date: day("2024-03-08"), category: .imaging, title: "Hip MRI")
    let cardio = orderVisit("2024-04-01", title: "Cardiology consultation", person: owner.id, [])
    let gp = orderVisit("2024-05-01", title: "Follow-up", specialty: .generalPractice, person: owner.id, [])
    var archive = Archive(people: [owner, child], events: [ordered, blood, earlier, childs, xray, hip, cardio, gp])

    check("a test is found by its result's name", archive.likelyResults(for: tsh.id).map(\.id) == [blood.id])
    check("not one from before, not another person's", !archive.likelyResults(for: tsh.id).contains { [earlier.id, childs.id].contains($0.id) })
    check("an examination by its title", archive.likelyResults(for: elbow.id).map(\.id) == [xray.id])
    check("one MRI is not another", archive.likelyResults(for: shoulder.id).isEmpty)
    check("a specialist by the visit to one", archive.likelyResults(for: heart.id).map(\.id) == [cardio.id])
    check("a return visit by the same kind of doctor", archive.likelyResults(for: back.id).map(\.id) == [gp.id])
    let offered = archive.ordersToAnswer(with: blood.id, asOf: today)
    check("a result is offered the orders before it, likely first",
          offered.likely.map(\.id) == [tsh.id] && offered.others.count == 4)

    archive.link(order: tsh.id, toResult: childs.id)
    check("another person's record does not answer", archive.event(id: childs.id)?.answers == [])
    archive.link(order: tsh.id, toResult: ordered.id)
    check("nor the order's own record", archive.event(id: ordered.id)?.answers == [])
    archive.link(order: tsh.id, toResult: blood.id)
    archive.link(order: tsh.id, toResult: blood.id)
    func state(_ order: CareOrder) -> CareItem.State? { archive.careItems(asOf: today).first { $0.id == order.id }?.state }
    check("a linked result settles the order, once", state(tsh) == .settled && archive.event(id: blood.id)?.answers == [tsh.id])
    archive.reopen(blood.id)
    check("a result in a draft waits to be checked", state(tsh) == .awaitingCheck)
    archive.confirm(blood.id)
    archive.unlink(order: tsh.id, fromResult: blood.id)
    check("unlinked: open again", state(tsh) == .open)
    archive.link(order: tsh.id, toResult: blood.id)
    archive.removeEvent(id: blood.id)
    check("the result deleted: open again", state(tsh) == .open)
    archive.setClosure(.done, forOrder: elbow.id)
    check("done without a record", state(elbow) == .settled)
    archive.setClosure(nil, forOrder: elbow.id)
    check("and back", state(elbow) == .open)
    archive.link(order: heart.id, toResult: cardio.id)
    archive.removeEvent(id: ordered.id)
    check("the visit deleted: no links to its orders are left", archive.event(id: cardio.id)?.answers == [])

    var typed = Archive(events: [orderVisit("2024-01-01", state: .draft, [CareOrder(name: " "), tsh])])
    typed.confirm(typed.events[0].id)
    check("an order left empty is dropped when checked", typed.events[0].orders == [tsh])
    check("orders are searched", typed.events[0].searchableText.contains("TSH"))
}

private func checkOrderProposals() {
    section("Orders: suggestions for confirmed records")

    let tsh = CareOrder(name: "TSH"), echo = CareOrder(kind: .examination, name: "Echocardiography")
    let seen = orderVisit("2024-03-01", []), result = MedicalEvent(date: day("2024-03-05"), category: .laboratory, title: "TSH")
    var archive = Archive(events: [seen, result])
    archive.giveUnownedToPrimaryPerson()
    let proposal = OrderProposal(recordID: seen.id, source: .assistant("Claude"), orders: [tsh, echo],
                                 links: [.init(orderID: tsh.id, recordID: result.id)])
    archive.proposals = [proposal]
    let untouched = archive

    check("a suggestion waits without touching the record", archive.proposalCount == 1 && archive.events.allSatisfy { $0.orders.isEmpty })
    check("and is not due", CarePlan(archive: archive, now: today).isEmpty)
    archive.accept(proposal.id)
    check("added: the orders are the record's, the result answers",
          archive.event(id: seen.id)?.orders == [tsh, echo] && archive.event(id: result.id)?.answers == [tsh.id] && archive.proposals.isEmpty)
    check("the record stays checked", archive.event(id: seen.id)?.state == .confirmed)
    archive.restore(proposal, linked: proposal.links)
    check("undone: as before", archive.events.map(\.orders) == untouched.events.map(\.orders)
          && archive.events.map(\.answers) == untouched.events.map(\.answers) && archive.proposals == [proposal])
    archive.accept(proposal.id, orders: [echo.id])
    check("a row left out is not added, nor its result",
          archive.event(id: seen.id)?.orders == [echo] && archive.event(id: result.id)?.answers == [])

    var dismissed = untouched
    dismissed.dismiss(proposal.id)
    check("dismissed: gone, nothing added", dismissed.proposals.isEmpty && dismissed.events == untouched.events)
    var deleted = untouched
    deleted.removeEvent(id: result.id)
    check("the result deleted: its link leaves the suggestion", deleted.proposals.first?.links == [] && deleted.proposals.first?.orders.count == 2)
    deleted.removeEvent(id: seen.id)
    check("the record deleted: the suggestion goes", deleted.proposals.isEmpty)
}

private func checkOrderChanges() {
    section("Orders: what an assistant may do")

    let claude = RecordSource.assistant("Claude")
    let owner = Person(fullName: "John Appleseed"), child = Person(fullName: "Lily Appleseed")
    let tsh = CareOrder(name: "TSH")
    let seen = orderVisit("2024-03-01", person: owner.id, [tsh])
    let result = MedicalEvent(personID: owner.id, date: day("2024-03-05"), category: .laboratory, title: "Echo")
    let before = MedicalEvent(personID: owner.id, date: day("2024-02-05"), title: "Earlier")
    let childs = MedicalEvent(personID: child.id, date: day("2024-04-05"), title: "Child's")
    var archive = Archive(people: [owner, child], events: [seen, result, before, childs])

    func refusal(_ change: AssistantChange) -> String? {
        var copy = archive
        do { try copy.apply(change, now: today); return nil } catch { return (error as? AssistantChangeRefusal)?.reason ?? "?" }
    }
    func propose(_ record: UUID, _ orders: [CareOrder], _ links: [OrderProposal.Link] = []) -> AssistantChange {
        AssistantChange(source: claude, kind: .proposeOrders, recordID: record,
                        proposal: OrderProposal(recordID: record, source: claude, orders: orders, links: links))
    }

    let echo = CareOrder(kind: .examination, name: "Echocardiography", closure: .done)
    let records = archive.events
    _ = try? archive.apply(propose(seen.id, [CareOrder(name: "tsh"), echo], [.init(orderID: echo.id, recordID: result.id)]), now: today)
    check("a suggestion leaves every record as it was", archive.events == records && archive.proposals.count == 1)
    check("what the record already has is not suggested again", archive.proposals.first?.orders.map(\.name) == ["Echocardiography"])
    check("an assistant cannot close an order", archive.proposals.first?.orders.first?.closure == nil)
    check("the link keeps pointing at its order", archive.proposals.first?.links.first?.orderID == archive.proposals.first?.orders.first?.id)
    _ = try? archive.apply(propose(seen.id, [CareOrder(name: "ALT")]), now: today)
    check("a new suggestion replaces the waiting one", archive.proposals.map { $0.orders.map(\.name) } == [["ALT"]])

    check("nothing new is refused", refusal(propose(seen.id, [CareOrder(name: "TSH")])) != nil)
    check("a result from before the order is refused", refusal(propose(seen.id, [], [.init(orderID: tsh.id, recordID: before.id)])) != nil)
    check("another person's result is refused", refusal(propose(seen.id, [], [.init(orderID: tsh.id, recordID: childs.id)])) != nil)
    check("an order without a name is refused", refusal(propose(seen.id, [CareOrder(name: " ")])) != nil)
    check("an unknown record is refused", refusal(propose(UUID(), [echo])) != nil)
    check("a checked record's orders are not changed directly",
          refusal(AssistantChange(source: claude, kind: .updateDraft, recordID: seen.id, fields: DraftFields(orders: [echo]))) != nil)

    // Drafts
    let draftID = UUID()
    let created = AssistantChange(source: claude, kind: .createDraft, recordID: draftID, fields: DraftFields(
        date: day("2024-05-01"), title: "Visit", orders: [CareOrder(name: "TSH", due: day("2026-09")), echo], answers: [tsh.id]))
    _ = try? archive.apply(created, now: today)
    check("a draft takes orders, in the future too, and what it answers",
          archive.event(id: draftID)?.orders.count == 2 && archive.event(id: draftID)?.answers == [tsh.id])
    check("orders travel in change format 2, the rest in 1",
          created.version == 2 && AssistantChange(source: claude, kind: .createDraft, fields: DraftFields(title: "x")).version == 1)
    let kept = archive.event(id: draftID)!.orders[0].id
    archive.link(order: kept, toResult: draftID)
    _ = try? archive.apply(AssistantChange(source: claude, kind: .updateDraft, recordID: draftID, fields: DraftFields(
        orders: [CareOrder(name: "TSH", due: day("2026-10"))])), now: today)
    check("an order rewritten keeps its id", archive.event(id: draftID)?.orders.map(\.id) == [kept]
          && archive.event(id: draftID)?.orders.first?.due == day("2026-10"))
    check("a draft's orders are written, not suggested", refusal(propose(draftID, [CareOrder(name: "ALT")])) != nil)
    func answering(_ id: UUID) -> AssistantChange {
        AssistantChange(source: claude, kind: .updateDraft, recordID: draftID, fields: DraftFields(answers: [id]))
    }
    check("answering an unknown order is refused", refusal(answering(UUID())) != nil)
    check("answering its own order is refused", refusal(answering(kept)) != nil)
}

private func checkOrderServer() {
    section("Orders: the server")

    let folder = FileManager.default.temporaryDirectory.appending(path: "medicalid-orders-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let owner = Person(fullName: "John Appleseed")
    let seen = orderVisit("2024-03-01", person: owner.id, [])
    let result = MedicalEvent(personID: owner.id, date: day("2024-03-05"), category: .diagnostics, title: "Echocardiography")
    let url = folder.appending(path: "Archive.json")
    try? encoder.encode(Archive(people: [owner], events: [seen, result])).write(to: url)
    let bytes = try? Data(contentsOf: url)

    let reader = ArchiveReader(root: folder)
    let reads = ReadTools(reader: reader)
    let writes = WriteTools(reader: reader, readTools: reads, applyTimeout: 0.2)
    func json(_ result: ReadTools.Result) -> JSONValue? {
        try? JSONDecoder().decode(JSONValue.self, from: Data((result.content.first?["text"]?.string ?? "").utf8))
    }
    let reply = writes.call("propose_orders", arguments: [
        "id": .string(seen.id.uuidString),
        "orders": [
            ["kind": "examination", "name": "Echocardiography", "results": [.string(result.id.uuidString)]],
            ["kind": "visit", "name": "Return visit", "due": "2024-06", "timing": "in three months"],
        ],
    ])
    check("propose_orders is queued", !reply.isError && json(reply)?["status"]?.string == "queued")
    check("and says who decides", json(reply)?["state"]?.string == "waiting for the person")
    check("the archive file is not touched", (try? Data(contentsOf: url)) == bytes)
    let record = json(reads.call("get_record", arguments: ["id": .string(seen.id.uuidString)]))
    check("get_record tells of the suggestion, not of orders", record?["suggestionWaiting"] != nil && record?["orders"] == nil)
    check("an unknown kind is refused", writes.call("propose_orders", arguments: [
        "id": .string(seen.id.uuidString), "orders": [["kind": "wish", "name": "x"]]]).isError)

    let draft = writes.call("create_draft", arguments: [
        "date": "2024-04-01", "category": "consultation", "title": "Visit",
        "orders": [["kind": "test", "name": "TSH", "every_months": 12]],
    ])
    check("create_draft takes orders", !draft.isError)
    let open = json(reads.call("get_summary", arguments: [:]))?["openOrders"]?.array ?? []
    check("get_summary lists what is open", open.map { $0["name"]?.string } == ["TSH"] && open.first?["due"]?.string == "2025-04-01")
    check("the guide tells where orders go", ArchiveGuide.text.contains("propose_orders") && ArchiveGuide.text.contains("never your own advice"))
}
