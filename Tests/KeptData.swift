import Foundation

/// Checks that what version 2.0 no longer shows is still kept: the first aid
/// kit of 1.0 goes through "opened and saved" unchanged (DECISIONS п. 6, 22),
/// and its leaflets stay out of the unprocessed documents.
func checkKeptData() {
    section("What has no screen any more is still kept")

    let leaflet = StoredDocument(
        originalFilename: "leaflet.pdf", relativePath: "Originals/2026/leaflet.pdf",
        contentHash: "hash", byteSize: 2048, kind: .pdf, pageCount: 2
    )

    // Built as a file rather than from today's types: every field 1.0 wrote,
    // and a direction this version has no word for.
    let medicineID = UUID().uuidString
    let referenceID = UUID().uuidString
    let full = """
        {"id":"\(medicineID)","name":"Loratadine","purpose":"Hay fever","emoji":"🤧",
         "expiry":{"date":"2027-05-01","precision":"month"},
         "quantity":"10 tablets","instructions":"One a day, with water.",
         "attachments":[{"id":"\(referenceID)","documentID":"\(leaflet.id.uuidString)"}],
         "kinds":["allergy","somethingNewer"],"addedAt":"2026-01-02T03:04:05Z"}
        """
    let bare = #"{"id":"\#(UUID().uuidString)","name":"Tweezers","attachments":[],"kinds":[],"addedAt":"2026-01-02T03:04:05Z"}"#
    let kit = #"{"medicines":[\#(full),\#(bare)],"hiddenKinds":["instruments","somethingNewer"]}"#

    var archive = Archive()
    archive.documents = [leaflet]
    guard var root = (try? encoder.encode(archive)).flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any],
          let before = try? JSONSerialization.jsonObject(with: Data(kit.utf8)) as? [String: Any]
    else { return check("a made-up file can be built", false) }

    for version in [2, 3, 4] {
        root["firstAidKit"] = before
        root["formatVersion"] = version
        guard let file = try? JSONSerialization.data(withJSONObject: root),
              let opened = try? decoder.decode(Archive.self, from: file),
              let saved = try? encoder.encode(opened),
              let after = (try? JSONSerialization.jsonObject(with: saved) as? [String: Any])?["firstAidKit"] as? [String: Any]
        else {
            check("format \(version): a file with a first aid kit opens and saves", false)
            continue
        }
        check("format \(version): opened and saved, the kit is word for word the same",
              missing(from: after, in: before).isEmpty)
        check("format \(version): its leaflet is used, not unprocessed",
              opened.status(ofDocumentID: leaflet.id) == .used && opened.inboxCount == 0)
    }

    root["firstAidKit"] = before
    if let file = try? JSONSerialization.data(withJSONObject: root), var opened = try? decoder.decode(Archive.self, from: file) {
        opened.removeDocument(id: leaflet.id)
        check("deleting the document lets go of it and keeps the medicine",
              opened.firstAidKit.medicines.count == 2 && opened.firstAidKit.medicines[0].attachments.isEmpty)
    }

    root["firstAidKit"] = nil
    if let file = try? JSONSerialization.data(withJSONObject: root), let opened = try? decoder.decode(Archive.self, from: file) {
        check("a file without one opens", opened.firstAidKit.medicines.isEmpty)
    } else {
        check("a file without one opens", false)
    }

    // Repeats further away than a year had only the page of 1.0 to be seen on.
    section("Planned vaccinations are all on the Summary")
    var family = Archive()
    func dose(_ title: String, monthsAgo: Int, every months: Int) -> MedicalEvent {
        let date = Calendar.current.date(byAdding: .month, value: -monthsAgo, to: .now)!
        return MedicalEvent(date: DateValue(date, precision: .day), category: .vaccination, title: title,
                            vaccinations: [Vaccination(name: title, booster: BoosterSchedule(afterMonths: months))])
    }
    for event in [dose("Influenza", monthsAgo: 13, every: 12), dose("Tetanus", monthsAgo: 12, every: 120),
                  dose("Tick-borne Encephalitis", monthsAgo: 30, every: 36), dose("Rabies", monthsAgo: 14, every: 12),
                  dose("Typhoid", monthsAgo: 30, every: 24)] {
        family.upsert(event)
    }
    let summary = PersonSummary(archive: family)
    check("everything due within a year is listed", summary.vaccinationsDue.count == 4)
    check("the rest is later, none is dropped", summary.vaccinationsLater.map(\.eventTitle) == ["Tetanus"])
}

/// The paths at which `after` does not say what `before` says. A field added
/// on the way is not a loss.
private func missing(from after: Any, in before: Any, path: String = "") -> [String] {
    switch (before, after) {
    case let (old as [String: Any], new as [String: Any]):
        old.flatMap { key, value in new[key].map { missing(from: $0, in: value, path: path + "." + key) } ?? [path + "." + key] }
    case let (old as [Any], new as [Any]):
        old.count == new.count ? zip(old, new).flatMap { missing(from: $1, in: $0, path: path + "[]") } : [path]
    default:
        (before as? NSObject) == (after as? NSObject) ? [] : [path]
    }
}
