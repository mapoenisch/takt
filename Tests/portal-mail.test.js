const { readFileSync } = require('node:fs');
const assert = require('node:assert/strict');
const { runInNewContext } = require('node:vm');

const mailScript = readFileSync(new URL('../Resources/Mail.js', `file://${__filename}`), 'utf8');
const sender = 'Mitteilungsservice der Bundesagentur für Arbeit <hinweis@service.arbeitsagentur.de>';
const subject = 'Neue Mitteilungen Ihrer Bundesagentur für Arbeit';
const evidence = 'Im Portal liegen neue Mitteilungen oder Postfachnachrichten für Sie vor.';

function message({ id, from = sender, title = subject, body = evidence, junk = false }) {
    return {
        dateReceived: () => new Date(), allHeaders: () => `From: ${from}\nMessage-ID: <${id}>`,
        subject: () => title, sender: () => from, messageId: () => id,
        content: () => body, junkMailStatus: () => junk
    };
}

function mailbox(messages) {
    const result = () => messages;
    result.dateReceived = () => messages.map(item => item.dateReceived());
    result.subject = () => messages.map(item => item.subject());
    const collection = () => messages;
    collection.whose = () => result;
    return { messages: collection };
}

const incoming = [
    message({ id: 'Erste@service.arbeitsagentur.de' }),
    message({ id: 'erste@service.arbeitsagentur.de' }),
    message({ id: 'Zweite@service.arbeitsagentur.de' }),
    message({ id: 'false1@example.test', from: 'Mitteilungsservice der Bundesagentur für Arbeit <me@arbeitsagentur.de.example.test>' }),
    message({ id: 'false2@example.test', from: 'Privatperson <me@arbeitsagentur.de>' }),
    message({ id: 'false3@example.test', title: `WG: ${subject}` }),
    message({ id: 'false4@example.test', body: 'Bitte bestätigen Sie umgehend Ihr Konto.' }),
    message({ id: 'false5@example.test', body: `Bitte ansehen.\n\n> ${evidence}` }),
    message({ id: 'false6@example.test', body: `${evidence}\nhttps://falsch.example.test` }),
    message({ id: 'false7@example.test', junk: true }),
    message({ id: 'account@example.test', title: 'Neues Passwort', from: 'Kontoservice <kontoservice@arbeitsagentur.de>' })
];

let sentReads = 0;
const application = () => ({
    accounts: () => [{}], inbox: mailbox(incoming),
    get sentMailbox() { sentReads++; return mailbox([]); }
});
function scan(options) {
    const context = { Application: application, argv: ['0', JSON.stringify(options)] };
    return JSON.parse(runInNewContext(`${mailScript}\nrun(argv);`, context));
}

const local = scan({ generalMail: false, portalMail: true });
assert.equal(sentReads, 0);
assert.equal(local.records.length, 0);
assert.equal(local.portalUnreadable, 0);
assert.deepEqual(local.portalRecords.map(record => record.id).sort(), [
    'erste@service.arbeitsagentur.de', 'zweite@service.arbeitsagentur.de'
]);
assert.equal(local.portalRecords[0].evidence, evidence);
assert.equal(local.portalRecords[0].subject, subject);
assert.ok(!JSON.stringify(local.portalRecords).includes('http'));
const disabled = scan({ generalMail: true, portalMail: false });
assert.equal(sentReads, 1);
assert.equal(disabled.portalRecords.length, 0);
assert.ok(disabled.records.every(record => !record.subject.endsWith(subject)));
console.log('BA-Mail-Signal, separate Einwilligung und Mailbox-Deduplizierung geprüft.');
