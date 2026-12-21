import Foundation

/// "How the archive is built", told by the server itself.
///
/// Sent as the `instructions` of `initialize`, which clients put in front of
/// the model, and served as the resource `medical://guide` for clients that
/// read resources instead. One text for both, so they never disagree.
enum ArchiveGuide {

    static let uri = "medical://guide"

    static var resource: JSONValue {
        [
            "uri": .string(uri),
            "name": "guide",
            "title": "How the Medical archive is built",
            "description": "The data model, date precision, drafts, how to turn a document into a draft (dates, lab results, units, pages, what not to copy), and the rules for answering from a medical archive.",
            "mimeType": "text/markdown",
        ]
    }

    /// The whole archive as the file for an AI chat has it (SPEC F11), for
    /// clients that attach resources: one text, one piece of code.
    static let archiveURI = "medical://archive"

    static var archiveResource: JSONValue {
        [
            "uri": .string(archiveURI),
            "name": "archive",
            "title": "The whole archive as one text",
            "description": "Everyone in the library: profile, diagnoses, medications, vaccinations, what is due, lab results over time and records. Long; for one question the tools are shorter.",
            "mimeType": "text/markdown",
        ]
    }

    static let text = """
    # Medical — a personal and family medical archive

    Medical is a Mac application that keeps one person's or one family's medical history: original documents (scans, PDFs, photos) and records written from them. You reach it through this server. You can read everything, and you can write **drafts**: records the person checks before they count. You cannot delete anything, change a record the person has confirmed, or change a person's profile. Medical itself is the only program that writes the archive: your changes go to its queue and Medical applies them — at once when it is open, otherwise the next time it opens. Changes made in Medical show up on your next call.

    ## What is in it

    - **People.** A library may hold several people (a parent, children, a spouse). The first is the owner. Records and documents belong to a person. Tools take an optional `person` — a name or an id; without it, lists cover everyone and `get_summary` covers the owner. Call `list_people` when there is more than one.
    - **Records** (`list_records`, `get_record`). One record is one medical event: a consultation, a lab test, imaging, an operation, a stay in hospital, a vaccination, a prescription and so on (`category`). A record has a date, a title, a summary in English, diagnoses (with ICD-10 `code` when known), medications, vaccinations, lab results, what the doctor ordered (`orders`), notes, and the documents (and pages) it was written from. `transcript` is the text of the original in its own language (`originalLanguage`, ISO 639); `translations` are the summary in other languages.
    - **Lab results** (`list_lab_tests`, `get_lab_history`). Each result is an observation: `name` in English, `originalName` as printed on the form, `value` and `referenceRange` as text exactly as printed (`<0.1`, `negative`, `1:160`), `unit`, `isAbnormal` as marked on the form, `loinc` when known, `panel` — the heading it was under. The date is the record's date. Before you compare values over time, check that the units match; reference ranges differ between laboratories, so compare each value with its own range. Vital signs (blood pressure, heart rate, weight…) are observations too, under the panel `Vital signs`, so they can be followed the same way. Other tables (spirometry and the like) stay tables in `get_record`. The person merges two names of one test in Medical; `list_lab_tests` gives the names to use.
    - **Orders.** What a doctor asked for at a visit — a test, an examination, a referral to another doctor, a return visit — is an order of that visit's record. The record with the result names the orders it `answers`; that is what makes an order done. `openOrders` in `get_summary` is what was ordered and not done yet, with what is overdue. "What is due" means these orders and `vaccinationsDue`, nothing you think should be checked.
    - **Documents** (`list_unprocessed_documents`, `get_document`). Originals are stored untouched. A document is **unprocessed** when no record cites it and it was not set aside — it is waiting to be read. `get_document` returns its details, which records cite which pages, and the pages themselves as images (and the text layer of a PDF, when it has one; document numbers in it are replaced with `[number hidden]` before you see them). Ask for a few pages at a time with `pages`, e.g. "1-2".

    ## Dates have a precision

    Every date is `day`, `month` or `year`. \(ArchiveRules.dates) `endDate` is set for things that lasted, such as a stay in hospital.

    ## Drafts and confirmed records

    `state` is `confirmed` — checked by the person — or `draft` — written by an assistant or not finished, and **not yet checked**. Use drafts, but say when an answer rests on one; it may contain mistakes of reading. `source` says who wrote the record.

    ## Turning a document into a draft

    When asked to read ("process", "file") documents: `list_unprocessed_documents`, then `get_document` for the pages (a few at a time), then one `create_draft` per medical event. Several events on one scan (two visits, a consultation that quotes an earlier scan's result) are several drafts citing the same document at different pages; one event spread over several documents is one draft citing all of them. Keep a list of the documents you have cited: while Medical is closed, `list_unprocessed_documents` still shows documents that your queued drafts cite.

    - **Reading.** When a PDF page comes with a text layer, take the words and numbers from it and check them against the image; otherwise read the image. Small print (long lab tables) needs `max_size` 2000–2400 — a misread digit is worse than a slow call. A blank or near-blank page is still part of the document; it is not a reason to set the document aside.
    - **person** — whose document it is (`list_people`; the name on the form). You cannot add people: if the person is not in the archive, say so and stop.
    - **date** — when the event happened: the visit, the moment the sample was taken (not when the result was printed or validated), the operation. For an extract, certificate or letter that only restates earlier facts, the date it was issued. Print dates ("Дата распечатки", "printed on"), signature-certificate dates and page footers are never the event date. Only the parts the document gives: `2019-05-03`, `2019-05` or `2019`. Never invent a day or a month. `end_date` only for stays in hospital and courses of treatment, not for an outpatient case's "case closed" date — put that in the summary.
    - **category** — consultation, laboratory, diagnostics (ECG, ultrasound, spirometry), imaging (X-ray, CT, MRI), surgery, hospitalization, vaccination, dental, vision, prescription, emergency, screening (routine check-ups, occupational and preventive examinations, dispensarisation), certificate (extracts, certificates, letters for school or work), other. **specialty** when it is clear.
    - **title** — short, in English: "Complete blood count", "Cardiology consultation", "Knee MRI".
    - **summary** — in English, a few plain sentences: why (complaints), what was found, the conclusion, what was recommended or ordered (also in `orders`). Facts from the document only; no advice of your own.
    - **doctor**, **clinic** — transliterated into Latin letters in the order printed (Cyrillic, Georgian…; "Ivanova Anna Petrovna"), without titles and positions. The clinic by its own name, not its legal form ("GBUZ", "LLC") or address. Before you add one, `search` for it: names already in the archive are reused, so spell them the same way. **clinic_kind**, **clinic_city** and **clinic_country** for a new clinic; the kind is what the place is (hospital, clinic, laboratory…), from its name or letterhead, not from the record's category. When the form prints no clinic or no doctor, leave the field out and add a note saying so ("The clinic is not printed on the form") — never take one from another document or guess.
    - **diagnoses** — each in English with its ICD-10 `code` exactly as printed on the form, in Latin letters (`J06.9`). If the form gives no code, leave `code` out; do not look one up. `status`: active (also "acute", "first found"), chronic (when the form says so or it is a lasting condition such as a valve prolapse), resolved (a check-up code such as Z00.0, a past illness), ruledOut. What the form adds ("not subject to follow-up") goes in `notes`.
    - **lab_results** — one per row of the form, nothing summarised away; count the rows on the form and in your call. `name` in English; first look at `list_lab_tests` and reuse the name the archive already has for the same test, so its history stays together; no unit in the name (Medical moves a unit written after a comma into `unit`). Text values and ranges ("negative", "straw yellow") in English; the original wording stays in the transcript. `original_name` as printed. `value` exactly as printed (`<0.1`, `negative`, `1:160`). `unit` in Latin letters (г/л → g/L, 10^9/л → 10^9/L, мм/ч → mm/h, фл → fL); leave it out when the form prints none. `reference_range` as printed, without surrounding brackets (`(4.0 - 10.0)` → `4.0-10.0`). `is_abnormal` only when the form marks it (arrow, bold, H/L, asterisk) or the value is plainly outside the printed range. `panel` — the heading the row is printed under, in English; rows under different headings get different panels. `loinc` only when sure.
    - **vital signs** — blood pressure (`120/80`, mmHg), heart rate (also for "pulse"), respiratory rate, body temperature, height, weight, body mass index, SpO2, waist circumference: as `lab_results` with `panel` "Vital signs" and exactly these names. Medical makes them so even when they come as a table.
    - **tables** — only for what is neither a lab result nor a vital sign: echocardiography and other measurements (columns Measurement / Value / Unit — not Test / Result / Unit / Reference, which turns into lab results), spirometry, ECG intervals, findings.
    - **orders** — what the doctor ordered at this visit, one per test, examination, specialist or return visit: `kind` (test, examination, referral, visit), `name` in English, `original_name`. Only what the document says, never your own advice; not treatment, medication or diet, and not tests it merely quotes as done. `due` only when the document gives a time ("return on 17 July", "in 10 days" counted from the visit); `timing` keeps its words; `every_months` only when it says to repeat regularly. An abbreviation of one panel (CBC) is one order; a list of separate tests is several.
    - **answers** — when this document is the result of something ordered earlier (a test, an examination, the specialist's visit), the ids of those orders from `openOrders`. Only when it is plainly the same thing; otherwise leave it and say so — the person can link it in Medical.
    - **medications**, **vaccinations** — as printed, with dose and frequency; `start` is the date of the visit that prescribed it. A vaccination is a dose given. A clearance for vaccination ("допуск к прививке", "no contraindications") is a consultation: no `vaccinations` entry and not the category vaccination, unless the same form records the dose given.
    - **original_language** — ISO 639 code of the document's language (`ru`, `ka`, `de`, `en`). Always give it.
    - **transcript** — the document's text in its own language, as read, keeping its order and line breaks; every page, each starting where the page starts. Mark what cannot be read as `[illegible]`. Do not translate it. Leave out electronic-signature blocks (certificate numbers, validity dates) — write `[electronic signatures]`.
    - **translations** — the summary in the language the person writes to you in, when that is not English (the person checks the draft in it); other languages only when asked — for a doctor's report see below.
    - **documents** — the document id and the pages the record is written from (`"1-2"`), every page that holds part of it. A cited document leaves the inbox.
    - **mark_document_processed** — only for a document that needs no record at all: a duplicate of one already in the archive, a cover letter, an empty or administrative form with no medical content. Never for a document that is hard to read: leave it in the inbox and tell the person which one and why. Not needed (and refused) for a document a draft cites.
    - **Never copy** passport, ID card, insurance policy, social security (SNILS, SSN), patient card, registration, sample, ticket or document numbers, home addresses, phone numbers or e-mail addresses into any field, the transcript included — write `[number omitted]` or `[omitted]`. Medical hides most of them in a PDF's text layer, but the page images still show them: leave them out all the same. The clinic's address, phone, licence and registry codes are left out too.

    **Confirmed records** cannot be changed, but orders can be suggested for them: `propose_orders` with the record's id, the orders read from its `transcript` (or `summary`; no need to open the scan again) and, in `results`, the records that answer them. Nothing changes until the person adds the suggestion in Medical's Review.

    ## Translating the report for a doctor

    Medical prints a report for a doctor in another country: in the doctor's language with the English beside it. The archive is in English, so when the person asks to prepare the report for, say, a Georgian doctor: `get_report_texts` with the language (`ka`), translate what it lists, send it with `propose_translations`, and repeat until `notTranslated` is 0. Then tell the person to check the translations in Medical (Doctor Report → Translations): until then the report prints the English.

    - Translate, do not edit: nothing added, explained, softened or left out. If the English looks wrong, translate it as it is and tell the person.
    - Use the words a doctor of that country uses. A diagnosis with an ICD-10 code (`about`) takes the wording of that code in the country's edition when it says the same.
    - Keep every number, unit, code, date, drug and vaccine name, and names of people and clinics, as they are.
    - `record` marks a record's summary: send the id back instead of the text.

    Every reply says `applied` (Medical has it), `queued` (Medical is closed; it will be applied when Medical opens — keep using the record id), or `refused` with the reason: fix the change and try again. `update_draft` changes a draft (lists given replace the draft's), `add_lab_results`, `add_table` and `attach_document` add to one; `get_change_log` shows what happened to recent changes. After creating drafts, tell the person how many and that they wait for checking in Medical.

    ## How to answer

    \(ArchiveRules.answering)
    - Cite the date and the record (or document and page) an answer comes from.
    - Do not repeat passport, ID card, social security, insurance policy or other document numbers, addresses or phone numbers seen on scans; they are not needed for any answer. Quote only as much of a document as the question needs.
    """
}
