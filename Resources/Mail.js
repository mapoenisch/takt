function headersOf(headerText) {
    const headers = {};
    const unfolded = String(headerText || "").replace(/\r?\n[ \t]+/g, " ");
    for (const line of unfolded.split(/\r?\n/)) {
        const colon = line.indexOf(":");
        if (colon < 1) continue;
        const key = line.slice(0, colon).toLowerCase();
        if (["message-id", "in-reply-to", "references", "list-id", "list-unsubscribe",
            "precedence", "auto-submitted", "from", "to"].includes(key)) {
            headers[key] = (headers[key] || "") + " " + line.slice(colon + 1).trim();
        }
    }
    return headers;
}

function messageIDs(value) {
    return Array.from(String(value || "").matchAll(/<([^<>\s]+)>/g), m => m[1].toLowerCase());
}

function plausibleContact(value) {
    return (String(value || "").match(/[\w.+%-]+@[\w.-]+\.[a-z]{2,}/i) || [""])[0].toLowerCase();
}

function normalizedSubject(value) {
    return value.replace(/^\s*((re|aw|sv|fw|fwd|wg):\s*)+/i, "").trim().toLowerCase();
}

function topicScore(subject, options) {
    const scores = [
        ["Prüfungsvorbereitung", /prüfung|prüfungsanmeldung|prüfungstermin|\bihk\b|zertifizier|exam|bewertungsbogen/i, 10],
        ["Wohnungssuche", /wohnungs|besichtigung|mietvertrag|vermiet|mietangebot|jobcenter|übergabe|kaution|\bkdu\b/i, 9],
        ["Jobsuche", /vorstellungsgespräch|bewerbung|interview|personalauswahl|einladung zum gespräch|vertriebsinnendienst/i, 9]
    ];
    const focus = options && Array.isArray(options.focuses) ? options.focuses : scores.map(row => row[0]);
    const exactProjects = options && Array.isArray(options.projects) ? options.projects : [];
    const lower = subject.toLowerCase();
    const namedProject = exactProjects.some(name => name.length >= 4 && lower.includes(name.toLowerCase()));
    return (namedProject ? 8 : 0) +
        scores.reduce((total, [name, match, score]) => total + (focus.includes(name) && match.test(subject) ? score : 0), 0);
}

function metadata(raw, direction, options) {
    const header = headersOf(raw.headers);
    const sender = plausibleContact(raw.sender || header.from);
    const subject = String(raw.subject || "(Ohne Betreff)");
    const base = normalizedSubject(subject);
    const id = (messageIDs(header["message-id"])[0] || String(raw.messageID || "").replace(/[<>]/g, "")).trim().toLowerCase();
    const refs = [...messageIDs(header["in-reply-to"]), ...messageIDs(header.references)].slice(-30);
    const list = Boolean(header["list-id"] || header["list-unsubscribe"] || /\b(bulk|list|junk)\b/i.test(header.precedence || ""));
    const auto = Boolean(header["auto-submitted"] && header["auto-submitted"].trim().toLowerCase() !== "no");
    const noReply = /(?:^|[.\-_])(?:no[-_.]?reply|do[-_.]?not[-_.]?reply|newsletter|mailer-daemon)@/i.test(sender);
    const linkedin = /@([^.@]+\.)*linkedin\.com$/.test(sender);
    const genericLinkedIn = linkedin && /vernetzen|kontakt hinzufügen|connect with you|invitation to connect|net(z|w)erk|network/i.test(subject);
    const bulk = list || auto || noReply || genericLinkedIn;
    const topic = topicScore(subject, options);
    const contact = direction === "in" ? sender : plausibleContact(header.to);
    return { id, rawID: raw.messageID || id, refs, direction, sender, contact, subject, base, topic,
        bulk, linkedin, genericLinkedIn, when: raw.when, read: raw.read, junk: raw.junk };
}

function groupThreads(rows, now) {
    const parent = rows.map((_, i) => i);
    function root(index) {
        while (parent[index] !== index) {
            parent[index] = parent[parent[index]];
            index = parent[index];
        }
        return index;
    }
    function join(a, b) { parent[root(a)] = root(b); }
    const ids = new Map();
    const anchors = new Map();
    for (let i = 0; i < rows.length; i++) {
        const row = rows[i];
        if (row.id) {
            if (ids.has(row.id)) join(i, ids.get(row.id));
            else ids.set(row.id, i);
        }
    }
    for (let i = 0; i < rows.length; i++) {
        for (const ref of rows[i].refs) {
            if (ids.has(ref)) join(i, ids.get(ref));
            else if (anchors.has(ref)) join(i, anchors.get(ref));
            else anchors.set(ref, i);
        }
    }

    // Some clients omit thread headers. Only use a contact + exact cleaned subject
    // when an incoming and an outgoing message exist and one carries a reply prefix.
    const subjects = new Map();
    for (let i = 0; i < rows.length; i++) {
        const row = rows[i];
        if (row.bulk || !row.contact || row.base.length < 8) continue;
        const key = row.contact + "|" + row.base;
        const prior = subjects.get(key) || [];
        for (const j of prior) {
            const other = rows[j];
            if (row.direction !== other.direction &&
                (row.base !== row.subject.toLowerCase() || other.base !== other.subject.toLowerCase()) &&
                Math.abs(row.when - other.when) <= 14 * 86400000 &&
                !(row.refs.length && other.refs.length && root(i) !== root(j))) join(i, j);
        }
        prior.push(i);
        subjects.set(key, prior);
    }

    const groups = new Map();
    for (let i = 0; i < rows.length; i++) {
        const key = root(i);
        if (!groups.has(key)) groups.set(key, []);
        groups.get(key).push(rows[i]);
    }
    const ranked = [];
    for (const group of groups.values()) {
        const chronological = group.filter(row => !row.junk && !row.genericLinkedIn)
            .sort((a, b) => a.when - b.when);
        const distinct = chronological.filter((row, i) => !row.id ||
            chronological.findIndex(other => other.id === row.id) === i);
        const inbound = distinct.filter(row => row.direction === "in");
        if (inbound.length === 0) continue;
        const substantive = distinct.filter(row => row.direction === "out" || !row.bulk);
        const latest = distinct[distinct.length - 1];
        const focused = Math.max(...distinct.map(row => row.topic));
        const strong = substantive.some((left, i) =>
            left.direction === "in" && substantive.slice(i + 1).some((middle, j) =>
                middle.direction === "out" && substantive.slice(i + j + 2).some(right => right.direction === "in")));
        const reciprocal = substantive.some(row => row.direction === "out") && substantive.some(row => row.direction === "in");
        // A topic-specific confirmation or official invitation can be automated.
        // Marketing and generic LinkedIn invitations remain excluded.
        if (distinct.every(row => row.bulk) && focused === 0) continue;
        const age = Math.max(0, (now - latest.when) / 86400000);
        const rank = (strong ? 35 : reciprocal ? 23 : 0) + focused * 2 +
            (latest.direction === "in" ? 5 : 0) - age * 0.6 - (latest.bulk ? 8 : 0) - (latest.linkedin ? 10 : 0);
        const thread = strong ? "Echte Rückantwort" : reciprocal ? "Beidseitiger Austausch" :
            latest.bulk ? "Thematisch relevante automatische Nachricht" : "Eingangsnachricht";
        ranked.push({ distinct, latest, rank, thread });
    }
    return ranked.sort((a, b) => b.rank - a.rank || b.latest.when - a.latest.when);
}

function trimQuoted(content) {
    const lines = String(content || "").split(/\r?\n/);
    const kept = [];
    for (const line of lines) {
        if (/^\s*(On .{10,}wrote:|Am .{8,}schrieb.{0,75}:|[- ]{3,}(Original Message|Ursprüngliche Nachricht|Weitergeleitete Nachricht)|Von:.*@|From:.*@)/i.test(line) && kept.some(x => x.trim())) break;
        if (!/^\s*>/.test(line)) kept.push(line);
    }
    return kept.join("\n").trim().slice(0, 2050);
}

// Documented sample from Jobcenter Köln, slide 13. Only the displayed sender and
// template are published, so the BA domain is a filter, not sender authentication.
function portalSubject(value) {
    return String(value || "").trim().toLowerCase() === "neue mitteilungen ihrer bundesagentur für arbeit";
}

function portalSender(sender, headers) {
    const format = /^\s*"?Mitteilungsservice der Bundesagentur für Arbeit"?\s*<[^<>\s@]+@(?:[a-z0-9-]+\.)*arbeitsagentur\.de>\s*$/i;
    return format.test(sender) || format.test(headersOf(headers).from || "");
}

function portalProof(content) {
    const text = trimQuoted(content).replace(/\s+/g, " ");
    if (/https?:\/\/|www\.|<a\b/i.test(text)) return null;
    return (text.match(/\b(?:(?:in ihrem|im) )?portal\b[^.!?]{0,80}\bneue mitteilungen oder postfachnachrichten\b[^.!?]{0,35}\b(?:vor|eingegangen)\b[.!]?/i) || [null])[0];
}

function run(argv) {
    const mail = Application("com.apple.mail");
    const cutoff = new Date(Number(argv[0]) * 1000);
    const now = new Date();
    const options = argv.length > 1 ? JSON.parse(argv[1]) : null;
    const generalMail = options?.generalMail !== false;
    const portalMail = options?.portalMail === true;
    const rows = [];
    const portalRecords = [];
    const portalIDs = new Set();
    let unreadable = 0;
    let portalUnreadable = 0;
    const views = [];
    if ((generalMail || portalMail) && !Array.from(mail.accounts()).length) {
        throw new Error("Apple Mail hat keine eingerichteten Konten.");
    }
    if (generalMail || portalMail) views.push({ box: mail.inbox, direction: "in", date: "dateReceived", cap: 125 });
    if (generalMail) views.push({ box: mail.sentMailbox, direction: "out", date: "dateSent", cap: 90 });
    for (const view of views) {
        const checkPortal = portalMail && view.direction === "in";
        try {
            const matches = view.box.messages.whose({ [view.date]: { ">": cutoff } });
            const specifiers = Array.from(matches());
            let dates;
            try {
                dates = Array.from(matches[view.date]());
            } catch (error) {
                if (error.errorNumber === -1743) throw error;
                dates = specifiers.map(message => message[view.date]());
            }
            let subjects;
            if (checkPortal) {
                try { subjects = Array.from(matches.subject()); }
                catch (error) { if (error.errorNumber === -1743) throw error; }
            }
            const recent = specifiers.map((message, index) => ({ message, when: Number(new Date(dates[index])), index }))
                .filter(row => row.when >= Number(cutoff)).sort((a, b) => b.when - a.when);
            for (const [position, { message, when, index }] of recent.entries()) {
                const checkGeneral = generalMail && position < view.cap;
                if (!checkGeneral && !checkPortal) break;
                try {
                    const subject = subjects?.[index] ?? message.subject();
                    const possiblePortal = view.direction === "in" && portalSubject(subject);
                    if (!checkGeneral && !possiblePortal) continue;
                    if (portalSubject(normalizedSubject(String(subject || ""))) && (!possiblePortal || !checkPortal)) continue;
                    const headers = message.allHeaders();
                    const sender = message.sender();
                    const junk = view.direction === "in" && message.junkMailStatus();
                    if (junk) continue;
                    if (possiblePortal) {
                        if (!portalSender(sender, headers)) continue;
                        const id = (messageIDs(headersOf(headers)["message-id"])[0] ||
                            String(message.messageId() || "").replace(/[<>]/g, "").trim().toLowerCase());
                        if (!id || portalIDs.has(id)) continue;
                        const evidence = portalProof(message.content());
                        if (!evidence) continue;
                        portalIDs.add(id);
                        portalRecords.push({ id, subject, evidence, received: new Date(when).toISOString() });
                        continue;
                    }
                    if (!checkGeneral) continue;
                    const row = metadata({
                        headers, subject, sender, messageID: message.messageId(), when, junk
                    }, view.direction, options);
                    row.message = message;
                    rows.push(row);
                } catch (error) {
                    if (error.errorNumber === -1743) throw error;
                    if (checkGeneral) unreadable++;
                    if (checkPortal) portalUnreadable++;
                }
            }
        } catch (error) {
            if (error.errorNumber === -1743) throw error;
            if (generalMail) unreadable++;
            if (checkPortal) portalUnreadable++;
        }
    }
    const records = [];
    for (const thread of groupThreads(rows, Number(now)).slice(0, 23)) {
        const parts = [];
        for (const row of thread.distinct.slice(-5)) {
            try {
                const text = trimQuoted(row.message.content());
                if (text) parts.push((row.direction === "in" ? "Eingang" : "Gesendet") +
                    " · " + new Date(row.when).toISOString() + "\n" + text);
            } catch (error) {
                if (error.errorNumber === -1743) throw error;
                unreadable++;
            }
        }
        if (!parts.length) continue;
        records.push({
            messageID: thread.latest.rawID, key: thread.distinct[0].refs[0] || thread.distinct[0].id,
            subject: thread.latest.subject, body: parts.join("\n\n").slice(-7300),
            received: new Date(thread.latest.when).toISOString(), context: thread.thread,
            priority: Math.round(thread.rank)
        });
    }
    return JSON.stringify({ records, unreadable, portalRecords, portalUnreadable });
}
