import Foundation
import AppKit
import EventKit
import Contacts
import UserNotifications

extension NativeLifeBridge {
    // --- CONTACTS (CNContactStore) ---

    static func resolveContactHandles(query: String) -> [(name: String, emails: [String], phones: [String])] {
        let store = CNContactStore()
        guard requestContactsAccess(store) else { return [] }
        let keys: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactNicknameKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor
        ]
        let predicate = CNContact.predicateForContacts(matchingName: query)
        let matches = (try? store.unifiedContacts(matching: predicate, keysToFetch: keys)) ?? []
        return matches.map { c in
            let full = [c.givenName, c.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            let display = full.isEmpty ? c.nickname : full
            let emails = c.emailAddresses.map { $0.value as String }
            let phones = c.phoneNumbers.map { $0.value.stringValue }
            return (display, emails, phones)
        }
    }

    static func contactsFind(query: String) -> (ok: Bool, payload: String, summary: String, error: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return (false, "", "", "contacts-find requires `<name|all>`") }
        let store = CNContactStore()
        guard requestContactsAccess(store) else {
            return (false, "", "", "Contacts access denied - grant permission in System Settings > Privacy & Security > Contacts.")
        }
        let lower = q.lowercased()
        let hits: [(name: String, emails: [String], phones: [String])]
        if lower == "all" || lower == "tous" {
            let keys: [CNKeyDescriptor] = [
                CNContactGivenNameKey as CNKeyDescriptor,
                CNContactFamilyNameKey as CNKeyDescriptor,
                CNContactNicknameKey as CNKeyDescriptor,
                CNContactEmailAddressesKey as CNKeyDescriptor,
                CNContactPhoneNumbersKey as CNKeyDescriptor
            ]
            let req = CNContactFetchRequest(keysToFetch: keys)
            req.sortOrder = .userDefault
            var collected: [(name: String, emails: [String], phones: [String])] = []
            do {
                try store.enumerateContacts(with: req) { c, stop in
                    let full = [c.givenName, c.familyName].filter { !$0.isEmpty }.joined(separator: " ")
                    let display = full.isEmpty ? c.nickname : full
                    guard !display.isEmpty else { return }
                    let emails = c.emailAddresses.map { $0.value as String }
                    let phones = c.phoneNumbers.map { $0.value.stringValue }
                    collected.append((display, emails, phones))
                    if collected.count >= 100 { stop.pointee = true }
                }
            } catch {
                return (false, "", "", "Contacts list failed: \(error.localizedDescription)")
            }
            hits = collected.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        } else {
            hits = resolveContactHandles(query: q)
        }
        let lines = hits.map { h in
            var bits: [String] = []
            if !h.phones.isEmpty { bits.append("phone: \(h.phones.joined(separator: ", "))") }
            if !h.emails.isEmpty { bits.append("email: \(h.emails.joined(separator: ", "))") }
            return "- **\(h.name)**" + (bits.isEmpty ? "" : " · \(bits.joined(separator: " | "))")
        }
        let body = lines.isEmpty ? "(no contacts matched '\(q)')" : lines.joined(separator: "\n")
        return (true, "# CONTACTS: `\(q)` (\(hits.count))\nSource: dump-src\n\n\(body)", "\(hits.count) contact(s)", "")
    }

    static func contactsAdd(spec: String, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let parts = spec.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let fullName = parts.first, !fullName.isEmpty else {
            return (false, "", "contacts-add requires `<Full Name> [| <phone>] [| <email>] [| <company>]`")
        }
        var phone = parts.count >= 2 ? parts[1] : ""
        var email = parts.count >= 3 ? parts[2] : ""
        let company = parts.count >= 4 ? parts[3] : ""
        if email.isEmpty && phone.contains("@") {
            email = phone
            phone = ""
        }
        let nameParts = fullName.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let given = nameParts.first ?? fullName
        let family = nameParts.count > 1 ? nameParts.dropFirst().joined(separator: " ") : ""
        if dryRun { return (true, "dry-run add contact: \(fullName)", "") }
        let store = CNContactStore()
        guard requestContactsAccess(store) else {
            return (false, "", "Contacts access denied - grant permission in System Settings > Privacy & Security > Contacts.")
        }
        var previewLines = ["Name: \(fullName)"]
        if !phone.isEmpty { previewLines.append("Phone: \(phone)") }
        if !email.isEmpty { previewLines.append("Email: \(email)") }
        if !company.isEmpty { previewLines.append("Company: \(company)") }
        let existing = resolveContactHandles(query: fullName)
        if !existing.isEmpty {
            previewLines.append("Warning: \(existing.count) existing contact(s) already match '\(fullName)'.")
        }
        let auth = authorizeAIAction(
            category: .contacts,
            title: L10n.t("Add Contact?", "Ajouter ce contact ?"),
            subtitle: L10n.t("Creates a new card in Apple Contacts.", "Crée une nouvelle fiche dans Contacts."),
            body: previewLines.joined(separator: "\n"),
            confirmLabel: L10n.t("Add Contact", "Ajouter"), allowInteractive: allowInteractive, isWarning: false, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }
        let contact = CNMutableContact()
        contact.givenName = given
        contact.familyName = family
        if !company.isEmpty { contact.organizationName = company }
        if !phone.isEmpty {
            contact.phoneNumbers = [CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: phone))]
        }
        if !email.isEmpty {
            contact.emailAddresses = [CNLabeledValue(label: CNLabelHome, value: email as NSString)]
        }
        let saveReq = CNSaveRequest()
        saveReq.add(contact, toContainerWithIdentifier: nil)
        do {
            try store.execute(saveReq)
            var bits: [String] = []
            if !phone.isEmpty { bits.append(phone) }
            if !email.isEmpty { bits.append(email) }
            let detail = bits.isEmpty ? fullName : "\(fullName) (\(bits.joined(separator: ", ")))"
            return (true, detail, "")
        } catch {
            return (false, "", "failed to add contact: \(error.localizedDescription)")
        }
    }

    static func contactsEdit(query: String, body: String, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return (false, "", "contacts-edit requires `<name>` with `key: value` lines below (email:, phone:, name:, first:, last:, nickname:, company:, set email:, set phone:)") }
        let kvLines = body
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.contains(":") }
        guard !kvLines.isEmpty else { return (false, "", "contacts-edit requires `key: value` lines below (e.g. `email: user@example.com`, `phone: +216...`, `company: Acme`)") }
        let store = CNContactStore()
        guard requestContactsAccess(store) else {
            return (false, "", "Contacts access denied - grant permission in System Settings > Privacy & Security > Contacts.")
        }
        let keys: [CNKeyDescriptor] = [
            CNContactIdentifierKey as CNKeyDescriptor,
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactNicknameKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor
        ]
        let predicate = CNContact.predicateForContacts(matchingName: q)
        let matches = (try? store.unifiedContacts(matching: predicate, keysToFetch: keys)) ?? []
        guard !matches.isEmpty else { return (false, "", "no contact matched '\(q)'") }
        let target = matches.first(where: {
            let full = [$0.givenName, $0.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            return full.caseInsensitiveCompare(q) == .orderedSame || $0.nickname.caseInsensitiveCompare(q) == .orderedSame
        }) ?? matches[0]
        guard let mutable = target.mutableCopy() as? CNMutableContact else {
            return (false, "", "failed to prepare contact for editing")
        }
        let currentFull = [target.givenName, target.familyName].filter { !$0.isEmpty }.joined(separator: " ")
        let display = currentFull.isEmpty ? (target.nickname.isEmpty ? q : target.nickname) : currentFull
        var changes: [String] = []
        for line in kvLines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !val.isEmpty else { continue }
            switch key {
            case "name", "full name", "fullname", "nom":
                let parts = val.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                mutable.givenName = parts.first ?? val
                mutable.familyName = parts.count > 1 ? parts.dropFirst().joined(separator: " ") : ""
                changes.append("name -> \(val)")
            case "first", "first name", "given", "prenom", "prénom":
                mutable.givenName = val
                changes.append("first -> \(val)")
            case "last", "last name", "family":
                mutable.familyName = val
                changes.append("last -> \(val)")
            case "nickname", "surnom":
                mutable.nickname = val
                changes.append("nickname -> \(val)")
            case "company", "org", "organization", "societe", "société":
                mutable.organizationName = val
                changes.append("company -> \(val)")
            case "email", "mail", "add email", "e-mail":
                let exists = mutable.emailAddresses.contains { ($0.value as String).caseInsensitiveCompare(val) == .orderedSame }
                if !exists {
                    mutable.emailAddresses.append(CNLabeledValue(label: CNLabelHome, value: val as NSString))
                    changes.append("add email -> \(val)")
                }
            case "set email", "replace email":
                mutable.emailAddresses = [CNLabeledValue(label: CNLabelHome, value: val as NSString)]
                changes.append("set email -> \(val)")
            case "phone", "tel", "add phone", "tél":
                let digits = val.filter { $0.isNumber }
                let exists = mutable.phoneNumbers.contains {
                    $0.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) == val ||
                    (!digits.isEmpty && $0.value.stringValue.filter { $0.isNumber } == digits)
                }
                if !exists {
                    mutable.phoneNumbers.append(CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: val)))
                    changes.append("add phone -> \(val)")
                }
            case "set phone", "replace phone":
                mutable.phoneNumbers = [CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: val))]
                changes.append("set phone -> \(val)")
            default:
                return (false, "", "unknown contacts-edit key '\(key)' (use email:, set email:, phone:, set phone:, name:, first:, last:, nickname:, company:)")
            }
        }
        guard !changes.isEmpty else { return (false, "", "no new changes to apply for '\(display)' (values may already exist)") }
        if dryRun { return (true, "dry-run edit \(display): \(changes.joined(separator: ", "))", "") }
        var previewLines = ["Contact: \(display)"]
        if matches.count > 1 {
            previewLines.append("Warning: \(matches.count) contacts matched '\(q)'; updating '\(display)'.")
        }
        previewLines.append(contentsOf: changes.map { "• \($0)" })
        let auth = authorizeAIAction(
            category: .contacts,
            title: L10n.t("Update Contact?", "Modifier ce contact ?"),
            subtitle: L10n.t("Updates this card in Apple Contacts.", "Met à jour cette fiche dans Contacts."),
            body: previewLines.joined(separator: "\n"),
            confirmLabel: L10n.t("Save Changes", "Enregistrer"), allowInteractive: allowInteractive, isWarning: false, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }
        let saveReq = CNSaveRequest()
        saveReq.update(mutable)
        do {
            try store.execute(saveReq)
            return (true, "\(display) (\(changes.joined(separator: ", ")))", "")
        } catch {
            return (false, "", "failed to update contact: \(error.localizedDescription)")
        }
    }

    static func contactsDelete(query: String, dryRun: Bool, allowInteractive: Bool, batch: BatchPermissionContext? = nil) -> (ok: Bool, detail: String, error: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return (false, "", "contacts-delete requires `<name>`") }
        let store = CNContactStore()
        guard requestContactsAccess(store) else {
            return (false, "", "Contacts access denied - grant permission in System Settings > Privacy & Security > Contacts.")
        }
        let keys: [CNKeyDescriptor] = [
            CNContactIdentifierKey as CNKeyDescriptor,
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactNicknameKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor
        ]
        let predicate = CNContact.predicateForContacts(matchingName: q)
        let matches = (try? store.unifiedContacts(matching: predicate, keysToFetch: keys)) ?? []
        guard !matches.isEmpty else { return (false, "", "no contact matched '\(q)'") }
        let target = matches.first(where: {
            let full = [$0.givenName, $0.familyName].filter { !$0.isEmpty }.joined(separator: " ")
            return full.caseInsensitiveCompare(q) == .orderedSame || $0.nickname.caseInsensitiveCompare(q) == .orderedSame
        }) ?? matches[0]
        let currentFull = [target.givenName, target.familyName].filter { !$0.isEmpty }.joined(separator: " ")
        let display = currentFull.isEmpty ? (target.nickname.isEmpty ? q : target.nickname) : currentFull
        if dryRun { return (true, "dry-run delete contact: \(display)", "") }
        let phones = target.phoneNumbers.map { $0.value.stringValue }
        let emails = target.emailAddresses.map { $0.value as String }
        var previewLines = ["Name: \(display)"]
        if !phones.isEmpty { previewLines.append("Phone: \(phones.joined(separator: ", "))") }
        if !emails.isEmpty { previewLines.append("Email: \(emails.joined(separator: ", "))") }
        if matches.count > 1 {
            previewLines.append("Warning: \(matches.count) contacts matched '\(q)'; deleting only '\(display)'.")
        }
        let auth = authorizeAIAction(
            category: .contacts,
            title: L10n.t("Delete Contact?", "Supprimer ce contact ?"),
            subtitle: L10n.t("Removes this card from Apple Contacts.", "Supprime définitivement cette fiche de Contacts."),
            body: previewLines.joined(separator: "\n"),
            confirmLabel: L10n.t("Delete", "Supprimer"), allowInteractive: allowInteractive, isWarning: true, batch: batch
        )
        guard auth.allowed else { return (false, "", auth.reason) }
        guard let mutable = target.mutableCopy() as? CNMutableContact else {
            return (false, "", "failed to prepare contact for deletion")
        }
        let saveReq = CNSaveRequest()
        saveReq.delete(mutable)
        do {
            try store.execute(saveReq)
            return (true, "deleted \(display)", "")
        } catch {
            return (false, "", "failed to delete contact: \(error.localizedDescription)")
        }
    }

}
