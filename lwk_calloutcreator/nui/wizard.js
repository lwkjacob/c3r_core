// lwk_calloutcreator: the wizard. One question at a time: the call, who's there, what really happened, what they say,
// anything to find, where. It keeps its own simple model (w) and builds the full callout data (a doc, as the expert
// editor makes) from it when saved: the card, rules, action scenes and ending all come from people's roles and how they act.
// Uses app.js's helpers (h, btn, field, dropdown, picker, toast...). The doc carries w as doc.wizard, so it opens here again.
'use strict';

// ─── what can be picked ───────────────────────────────────────────────────────────────────────────────────────

const ROLES = {
  caller: { label: 'Caller', say: 'The person who rang 911', where: 'Where the caller waits for police', talks: true,
    asks: ['What happened?', 'What did they look like?', 'Where did they go?'] },
  witness: { label: 'Witness', say: 'Saw what happened', where: 'Where the witness is, nearby', talks: true,
    asks: ['What did you see?', 'What did they look like?'] },
  victim: { label: 'Victim', say: 'It happened to them', where: 'Where the victim is', talks: true,
    asks: ['Are you hurt?', 'What happened?', 'Do you know who did it?'] },
  suspect: { label: 'Suspect', say: 'The one the call is about', where: 'Where the suspect is: nearby, but not right beside the caller', suspect: true,
    asks: ['Where were you just now?', 'Do you know why we are here?', 'Is there anything you want to tell me?'] },
  bystander: { label: 'Bystander', say: 'Just there, knows a little', where: 'Where the bystander stands',
    asks: ['Did you see anything?'] },
};
const TRUTHS = [['innocent', 'Innocent: did nothing wrong'], ['guilty', 'Guilty: did it'], ['drunk', 'Drunk'], ['drugs', 'Has drugs on them'],
  ['warrant', 'Wanted on a warrant']];
const ACTS = [['calm', 'Stays calm and talks'], ['runs', 'Runs when asked for ID'], ['flees', 'Runs as soon as police get close'],
  ['fists', 'Attacks the officer with fists'], ['knife', 'Pulls a knife on the officer'], ['gun', 'Opens fire on the officer'],
  ['standoff', 'Holds a gun, has to be talked down']];
const DOING = [['impatient', 'Waiting', 'WORLD_HUMAN_STAND_IMPATIENT'], ['phone', 'On the phone', 'WORLD_HUMAN_STAND_MOBILE'],
  ['smoke', 'Smoking', 'WORLD_HUMAN_SMOKING'], ['drink', 'Drinking', 'WORLD_HUMAN_DRINKING'], ['hang', 'Hanging about', 'WORLD_HUMAN_HANG_OUT_STREET'],
  ['lean', 'Leaning', 'WORLD_HUMAN_LEANING'], ['stand', 'Just standing', '']];
const OFTEN = [[3, 'Often'], [2, 'Sometimes'], [1, 'Rarely']];

// ─── a new model, and the starters ────────────────────────────────────────────────────────────────────────────

let wseq = 0;
const wid = (p, taken) => { let id; do { id = p + ++wseq; } while (taken.includes(id)); return id; };

function wPerson(w, role, label) {
  const id = wid('p', w.cast.map((p) => p.id));
  const r = ROLES[role];
  w.cast.push({ id, role, label: label || r.label, sex: 'random', model: '', doing: role === 'caller' ? 'impatient' : 'stand' });
  w.asks[id] = r.asks.map((label, i) => ({ id: 'c_q' + (i + 1), label }));
  for (const t of w.truths) t.roles[id] = wRoleIn(role);
  return id;
}
function wRoleIn(role) { return { truth: role === 'suspect' ? 'guilty' : 'innocent', act: 'calm', finds: [], says: {} }; }
function wTruth(w, name) {
  const t = { id: wid('t', w.truths.map((x) => x.id)), name: name || '', often: 2, mdt: '', roles: {}, show: {} };
  for (const p of w.cast) t.roles[p.id] = wRoleIn(p.role);
  w.truths.push(t);
  return t;
}
function wBlank() {
  const w = { v: 1, name: '', priority: 2, reports: [''], voice: '', cast: [], asks: {}, truths: [], finds: [], where: [] };
  wTruth(w, 'What usually happens');
  wPerson(w, 'caller');
  wPerson(w, 'suspect', 'Man');
  return w;
}

// The starters: each a finished small callout, to change into your own.
function wStarter(kind) {
  const w = { v: 1, name: '', priority: 2, reports: [], voice: '', cast: [], asks: {}, truths: [], finds: [], where: [] };
  const say = (t, pid, answers) => { const r = t.roles[pid]; w.asks[pid].forEach((q, i) => { const a = answers[i]; if (a) r.says[q.id] = typeof a === 'string' ? { text: a } : a; }); };
  if (kind === 'shoplift') {
    Object.assign(w, { name: 'Shoplifting', priority: 3, voice: 'call_robbery', reports: ['Store clerk reports a man has just walked out without paying.', 'Caller says someone has left the shop with stolen goods.'] });
    const a = wTruth(w, 'He really stole it'), b = wTruth(w, 'He paid, the till got it wrong');
    a.often = 3; a.mdt = 'Shoplifting.'; b.mdt = 'Shoplifting report: a till fault.';
    const clerk = wPerson(w, 'caller', 'Clerk'), man = wPerson(w, 'suspect', 'Man');
    w.asks[man][1].label = 'Were you in the store just now?';
    say(a, clerk, ['He filled his jacket off the shelves and walked straight out.', 'Grey hoodie, thirties, carrying a bag.', 'Up the street. He was not even running.']);
    say(a, man, ['Walking. Just walking.', { text: '...Alright. I took some stuff. I have got nothing at home.', lie: 'What store? I have not been in any store.' }, 'No.']);
    a.roles[man].finds = ['Razor blades and steaks, security tags still on'];
    a.roles[man].act = 'runs';
    say(b, clerk, ['The alarm went off when he walked out. I did not see him pay.', 'Grey hoodie, thirties, carrying a bag.', 'Up the street.']);
    say(b, man, ['Shopping. I have got the receipt.', 'Yes, I bought my dinner. Why?', 'The self-checkout was playing up, if that helps.']);
    b.roles[man].truth = 'innocent';
    b.roles[man].finds = ['Receipt from the corner store, five minutes ago'];
  } else if (kind === 'fight') {
    Object.assign(w, { name: 'Disturbance', priority: 2, reports: ['Caller reports two people shouting in the street, it may turn physical.', 'Neighbour says there is a fight starting outside.'] });
    const a = wTruth(w, 'A drunk looking for a fight'), b = wTruth(w, 'Just an argument');
    a.mdt = 'Disturbance: a drunk man attacked officers.'; b.mdt = 'Disturbance: a verbal argument.';
    const caller = wPerson(w, 'caller', 'Neighbour'), man = wPerson(w, 'suspect', 'Man');
    say(a, caller, ['He has been shouting at everyone who walks past. He took a swing at someone.', 'Big guy, red shirt. Drunk.', 'Still out there, by the corner.']);
    say(a, man, ['Here! Where else?', 'Because people cannot mind their own business.', 'Get out of my face.']);
    a.roles[man].truth = 'drunk'; a.roles[man].act = 'fists';
    say(b, caller, ['Two of them shouting. I thought it would turn into a fight.', 'Red shirt.', 'By the corner.']);
    say(b, man, ['Right here, arguing with my brother. It is over now.', 'Because we were loud. Sorry.', 'No. We will keep it down.']);
    b.roles[man].truth = 'innocent';
  } else if (kind === 'armed') {
    Object.assign(w, { name: 'Person with a weapon', priority: 1, voice: 'call_armed', reports: ['Caller reports a man waving a knife around in the street.', 'Caller says a man is threatening people with a weapon.'] });
    const a = wTruth(w, 'He attacks'), b = wTruth(w, 'He can be talked down'), c = wTruth(w, 'It was a phone, not a knife');
    a.mdt = 'Armed person: he attacked officers.'; b.mdt = 'Armed person: talked down.'; c.mdt = 'Armed person report: no weapon found.'; c.often = 1;
    const caller = wPerson(w, 'caller'), man = wPerson(w, 'suspect', 'Man');
    say(a, caller, ['He had a knife out, shouting at people. He looked ready to use it.', 'Dark jacket, shaved head.', 'Over there, by the shops.']);
    a.roles[man].act = 'knife'; a.roles[man].finds = ['Kitchen knife'];
    say(b, caller, ['He had a gun. He keeps pointing it at himself, then at people.', 'Dark jacket, shaved head.', 'Over there, by the shops.']);
    b.roles[man].act = 'standoff'; b.roles[man].truth = 'guilty';
    say(c, caller, ['I thought it was a knife. He was waving something about.', 'Dark jacket, shaved head.', 'By the shops.']);
    say(c, man, ['Here. Waiting for a bus.', 'No idea.', 'It is a phone. Look.']);
    c.roles[man].truth = 'innocent';
  } else if (kind === 'suspicious') {
    Object.assign(w, { name: 'Suspicious person', priority: 3, reports: ['Caller reports a man looking into parked cars.', 'Caller says someone has been hanging around the street trying car doors.'] });
    const a = wTruth(w, 'Trying car doors'), b = wTruth(w, 'Looking for his own car'), c = wTruth(w, 'Wanted on a warrant');
    a.mdt = 'Suspicious person: attempted vehicle theft.'; b.mdt = 'Suspicious person: no offence.'; c.mdt = 'Suspicious person: wanted man located.';
    const caller = wPerson(w, 'caller'), man = wPerson(w, 'suspect', 'Man');
    w.asks[man][1].label = 'What were you doing with those cars?';
    say(a, caller, ['He went down the whole row pulling on door handles.', 'Hood up, young, thin.', 'Still out there.']);
    say(a, man, ['Nowhere. Here.', { text: 'Fine. I was looking for an open one. I did not take anything.', lie: 'What cars? I was just walking.' }, 'No.']);
    a.roles[man].act = 'runs'; a.roles[man].finds = ['Slim jim and a screwdriver'];
    say(b, caller, ['He has been staring into cars for ages. It looked dodgy.', 'Older guy, jacket.', 'Still out there.']);
    say(b, man, ['Looking for my car! I cannot remember where I parked it.', 'Looking in them to find mine. It is a silver one.', 'Only that I need to find my car.']);
    b.roles[man].truth = 'innocent';
    say(c, caller, ['He keeps looking up and down the street, like he is waiting for someone.', 'Hood up.', 'Still out there.']);
    c.roles[man].truth = 'warrant'; c.roles[man].act = 'flees';
  }
  return w;
}
const STARTERS = [['blank', 'Blank', 'A caller and a suspect, nothing filled in'], ['shoplift', 'Shoplifting', 'Did he steal it, or did the till get it wrong?'],
  ['fight', 'Disturbance', 'A drunk who fights, or just an argument'], ['armed', 'Person with a weapon', 'Attacks, talked down, or not a weapon at all'],
  ['suspicious', 'Suspicious person', 'A car thief, a lost owner, or a wanted man']];

// JSON from the server turns an empty map into a list: back to maps.
function wNorm(w) {
  const map = (x) => (x && typeof x === 'object' && !Array.isArray(x) ? x : {});
  w.asks = map(w.asks);
  for (const t of arr(w.truths)) {
    t.roles = map(t.roles);
    t.show = map(t.show);
    for (const k of Object.keys(t.roles)) { t.roles[k].says = map(t.roles[k].says); t.roles[k].finds = arr(t.roles[k].finds); }
  }
  for (const k of ['reports', 'cast', 'truths', 'finds', 'where']) w[k] = arr(w[k]);
  for (const k of Object.keys(w.asks)) w.asks[k] = arr(w.asks[k]);
  return w;
}

// ─── the wizard's model -> a full callout (doc) ───────────────────────────────────────────────────────────────

const talkers = (w) => w.cast.filter((p) => ROLES[p.role].talks);
const suspects = (w) => w.cast.filter((p) => ROLES[p.role].suspect);

function wPoints(w) {
  const first = talkers(w)[0] || w.cast[0];
  const people = first ? [first].concat(w.cast.filter((p) => p !== first)) : w.cast;
  return people.map((p) => ({ name: p.id, text: `${ROLES[p.role].where} (${p.label}).`, car: false, optional: false }))
    .concat(w.finds.map((k) => ({ name: k.id, text: `Where "${k.label || 'the clue'}" lies, on the ground.`, car: false, optional: false })));
}

function wCompile(w, id) {
  const T = talkers(w), SU = suspects(w);
  const card = [];
  for (const p of T) card.push({ id: 'talk_' + p.id, text: `Talk to the ${p.label.toLowerCase()}`, hint: ROLES[p.role].say + '.', who: 'one', after: [], blip: [p.id], hidden: false });
  for (const s of SU) card.push({ id: 'find_' + s.id, text: `Find the ${s.label.toLowerCase()}`, hint: 'Somewhere nearby.', who: 'one', after: [], blip: [s.id], hidden: T.length > 0 });
  if (SU.length) card.push({ id: 'deal', text: 'Deal with them: arrest, ticket or warn, or let them go', who: 'all', after: [], blip: [SU[0].id], hidden: true });
  const stories = [];
  const taken = [];
  for (const t of w.truths) {
    let sid = slug(t.name) || 'story';
    if (sid.startsWith('c_')) sid = 's' + sid;
    sid = unique(sid, taken);
    taken.push(sid);
    const people = [], rules = [], presets = [], clues = [];
    for (const p of w.cast) {
      const r = t.roles[p.id] || wRoleIn(p.role);
      const weapon = r.act === 'knife' ? 'WEAPON_KNIFE' : (r.act === 'gun' || r.act === 'standoff') ? 'WEAPON_PISTOL' : '';
      const items = arr(r.finds).filter((x) => (x || '').trim());
      if (weapon && !items.length) items.push(r.act === 'knife' ? 'Knife' : 'Pistol');
      const lines = [];
      for (const q of arr(w.asks[p.id])) {
        const a = r.says[q.id];
        if (!a || !(a.text || '').trim()) continue;
        if ((a.lie || '').trim()) lines.push({ q: q.id, kind: 'cracks', times: 2, deny: [{ text: a.lie, set: [] }], admit: [{ text: a.text, set: [{ fact: 'c_admit', value: 'yes' }] }], again: [{ text: a.text, set: [] }] });
        else lines.push({ q: q.id, kind: 'pick', answers: [{ text: a.text, set: [] }] });
      }
      const doing = DOING.find(([k]) => k === p.doing);
      people.push({ key: p.id, at: p.id, label: p.label, sex: p.sex, model: p.model || '',
        secret: { innocent: 'clean', guilty: 'nervous', drunk: 'drunk', drugs: 'drugs', warrant: 'warrant' }[r.truth] || 'clean',
        demeanor: ['fists', 'knife', 'gun', 'standoff'].includes(r.act) ? 'rude' : ['runs', 'flees'].includes(r.act) ? 'nervous' : '',
        scene: doing && doing[2] ? { kind: 'scenario', name: doing[2] } : { kind: 'none' },
        weapon, items, pockets: [], facts: [], questions: arr(w.asks[p.id]).map((q) => ({ id: q.id, label: q.label, needs: [] })), lines });
      // how they act
      if (r.act === 'runs') presets.push({ kind: 'bolt', who: p.id, chance: 100, line: 'I am not going back inside!' });
      else if (r.act === 'flees') rules.push({ when: { event: 'near', who: p.id, m: 25 }, ifs: [], actions: [{ kind: 'task', who: p.id, task: 'flee' }] });
      else if (r.act === 'fists') presets.push({ kind: 'shootout', who: p.id, chance: 100, near: 8, line: "Alright! Alright! I'm done!" });
      else if (r.act === 'knife') presets.push({ kind: 'shootout', who: p.id, chance: 100, near: 6, line: "Okay! I'm dropping it!" });
      else if (r.act === 'gun') presets.push({ kind: 'shootout', who: p.id, chance: 100, near: 25 });
      else if (r.act === 'standoff') presets.push({ kind: 'standoff', who: p.id, chance: 50, line: "Okay... okay. I'm putting it down.", defy: 'Stay back! Do not come any closer!' });
    }
    for (const k of w.finds) {
      const text = (t.show[k.id] || '').trim();
      if (text) clues.push({ key: k.id, at: k.id, label: k.label || 'Something', prop: k.prop || '', text });
    }
    for (const p of T) rules.push({ when: { event: 'contact', who: p.id }, ifs: [], actions: [{ kind: 'done', id: 'talk_' + p.id }] });
    for (const s of SU) {
      if (T.length) rules.push({ when: { event: 'timer', s: 1 }, ifs: [{ kind: 'done', objective: 'talk_' + T[0].id }], actions: [{ kind: 'reveal', id: 'find_' + s.id }] });
      rules.push({ when: { event: 'contact', who: s.id }, ifs: [], actions: [{ kind: 'done', id: 'find_' + s.id }, { kind: 'reveal', id: 'deal' }] });
    }
    const pre = (t.mdt || '').trim().slice(0, 200);
    const line = (x) => (pre ? pre + ' ' : '') + x;
    const ending = SU.length
      ? { mode: 'subject', subject: SU[0].id, decide: 'deal', heard: T[0] ? 'talk_' + T[0].id : '', left: 15, lines: {
          arrested: line('{name} was arrested.'), cited: line('{name} was given a ticket.'), warning: line('{name} was given a warning.'),
          released: line('{name} was spoken to and let go.'), fled: line('{name} got away.'), dead: line('{name} died at the scene.'),
          gone: line('{name} left the scene.'), left: line('Units cleared the scene.') } }
      : { mode: 'heard', heard: 'talk_' + (T[0] || w.cast[0]).id, left: 15, lines: { left: line('Units cleared the scene.') } };
    stories.push({ id: sid, weight: Number(t.often) || 2, needs: [], people, vehicles: [], clues, objectives: [], rules, presets, ending });
  }
  return { v: 1, id, name: w.name.trim(), priority: Number(w.priority) || 2, weight: 1, enabled: true, service: 'police', alert: '', voice: w.voice || '',
    reports: w.reports.filter((r) => (r || '').trim()), points: wPoints(w), locations: w.where, qsets: [], card, stories, wizard: w };
}

// ─── what's missing, per step ─────────────────────────────────────────────────────────────────────────────────

function wProblems(w, step) {
  const out = [];
  const all = !step;
  if (all || step === 'call') {
    if (!w.name.trim()) out.push(['call', 'Give the call a name.']);
    if (!w.reports.some((r) => (r || '').trim())) out.push(['call', 'Write what the caller says.']);
  }
  if (all || step === 'people') {
    if (!talkers(w).length) out.push(['people', 'Someone has to be there to talk to: add a Caller, Witness or Victim.']);
    if (w.cast.some((p) => !p.label.trim())) out.push(['people', 'Everyone needs a name (Clerk, Man, Neighbour...).']);
  }
  if (all || step === 'truths') {
    if (!w.truths.length) out.push(['truths', 'Add at least one version of what happened.']);
    if (w.truths.some((t) => !t.name.trim())) out.push(['truths', 'Give every version a short name.']);
  }
  if (all || step === 'finds') {
    if (w.finds.some((k) => !(k.label || '').trim())) out.push(['finds', 'Every thing to find needs a name.']);
  }
  if (all || step === 'where') {
    if (!w.where.length) out.push(['where', 'Place it somewhere, or use where you are standing.']);
    else if (w.where.some((l) => wPoints(w).some((p) => !(l.points || {})[p.name]))) out.push(['where', 'Someone was added after a place was set: place it again.']);
  }
  return out;
}

// ─── the screens ──────────────────────────────────────────────────────────────────────────────────────────────

const WSTEPS = [['start', 'Start'], ['call', 'The call'], ['people', "Who's there"], ['truths', 'What happened'], ['talk', 'What they say'],
  ['finds', 'Things to find'], ['where', 'Where'], ['review', 'Check & test']];

function wizardView() {
  const w = S.w;
  const steps = S.wnew ? WSTEPS : WSTEPS.filter(([k]) => k !== 'start');
  const i = steps.findIndex(([k]) => k === S.wstep);
  const body = ({ start: wStart, call: wCall, people: wPeople, truths: wTruths, talk: wTalk, finds: wFinds, where: wWhere, review: wReview })[S.wstep]();
  const issues = S.wstep === 'review' || S.wstep === 'start' ? [] : wProblems(w, S.wstep);
  const go = (k) => { S.wstep = k; document.getElementById('main').scrollTop = 0; render(); };
  return h('div', { class: 'wiz' },
    h('ol', { class: 'wsteps', 'aria-label': 'Steps' }, steps.map(([k, l], j) => h('li', { class: (j === i ? 'on' : j < i ? 'done' : '') },
      h('button', { type: 'button', onclick: () => go(k), 'aria-current': j === i ? 'step' : null }, h('span', { class: 'n' }, j < i ? '✓' : j + 1), l)))),
    h('div', { class: 'wbody' }, body),
    issues.length ? h('ul', { class: 'wissues' }, issues.map(([, t]) => h('li', {}, t))) : null,
    S.wstep === 'start' ? null : h('div', { class: 'wnav' },
      i > 0 ? btn('← Back', () => go(steps[i - 1][0])) : h('span'),
      i < steps.length - 1 ? btn('Next: ' + steps[i + 1][1] + ' →', () => {
        const hard = wProblems(w, S.wstep).filter(([s]) => s !== 'where');
        if (hard.length) return toast(hard[0][1], true);
        go(steps[i + 1][0]);
      }, 'go') : null));
}

function wStart() {
  return h('div', {}, h('h2', {}, 'What kind of call?'),
    help('Pick a starter to change into your own, or start blank. You can change everything afterwards.'),
    h('div', { class: 'tiles' }, STARTERS.map(([k, l, d]) => h('button', { type: 'button', class: 'tile', onclick: () => {
      S.w = k === 'blank' ? wBlank() : wStarter(k);
      if (k !== 'blank') S.w.name = S.w.name + ' (my version)';
      S.wstep = 'call';
      changed(true);
    } }, h('b', {}, l), h('span', {}, d)))),
    h('p', { class: 'help', style: 'margin-top: 18px' }, 'Want full control (rules, conditions, objectives) or to start from one of CODE3RESPONSE\'s own callouts? ',
      h('button', { type: 'button', class: 'link', onclick: () => newCallout(S.pack) }, 'Use the expert editor')));
}

function wCall() {
  const w = S.w;
  return h('div', {}, h('h2', {}, 'The call'),
    h('div', { class: 'grid' }, field(w, 'name', 'What is it called? (officers see this)', 'text', 'e.g. Shoplifting')),
    h('h3', {}, 'How urgent is it?'),
    h('div', { class: 'tiles three' }, [[1, 'Urgent', 'Someone is in danger'], [2, 'Normal', 'Needs a unit soon'], [3, 'Routine', 'No rush']].map(([v, l, d]) =>
      h('button', { type: 'button', class: 'tile' + (Number(w.priority) === v ? ' on' : ''), 'aria-pressed': Number(w.priority) === v ? 'true' : 'false',
        onclick: () => { w.priority = v; changed(true); } }, h('b', {}, l), h('span', {}, d)))),
    h('h3', {}, 'What does the 911 caller say?'),
    help('Write it so it fits every version of what happened: "A man walked out without paying" works whether he stole something or not. Add a second way of saying it for variety.'),
    strings(w.reports, 'e.g. Store clerk reports a man has just walked out without paying.', 'Another way of saying it', true),
    h('details', { class: 'more' }, h('summary', {}, 'Dispatcher voice line (optional)'),
      help("The name of a voice clip in lwk_control_assets/nui/voice (custom/... for your own). Empty: dispatch says \"Incoming 911 call\"."),
      h('div', { class: 'withbtn' }, h('input', { type: 'text', value: w.voice || '', placeholder: 'e.g. call_robbery', spellcheck: 'false',
        oninput: (e) => { w.voice = e.target.value.trim(); changed(false); } }), btn('Hear it', () => hear(w.voice), 'small'))));
}

function wPeople() {
  const w = S.w;
  return h('div', {}, h('h2', {}, "Who's there?"),
    help('Everyone at the scene. Their role decides what officers have to do: talk to the caller, find the suspect, deal with them.'),
    w.cast.map((p, i) => h('div', { class: 'card flat wperson' },
      h('div', { class: 'head' }, h('div', { class: 't' }, h('b', {}, p.label || ROLES[p.role].label), h('span', { class: 'muted' }, ROLES[p.role].say)),
        w.cast.length > 1 ? icon('✕', () => {
          w.cast.splice(i, 1);
          delete w.asks[p.id];
          for (const t of w.truths) delete t.roles[p.id];
          changed(true);
        }, 'Remove ' + p.label) : null),
      h('div', { class: 'body' },
        h('div', { class: 'chips big', role: 'group', 'aria-label': 'Role' }, Object.entries(ROLES).map(([k, r]) => h('button', { type: 'button', class: 'chip' + (p.role === k ? ' on' : ''),
          'aria-pressed': p.role === k ? 'true' : 'false', onclick: () => {
            const oldDefault = ROLES[p.role].label;
            p.role = k;
            if (p.label === oldDefault) p.label = r.label;
            changed(true);
          } }, r.label))),
        h('div', { class: 'grid' }, field(p, 'label', 'What officers see them as', 'text', 'e.g. Clerk, Man, Neighbour'),
          field(p, 'sex', 'Man or woman', 'sel', [['random', 'Either'], ['male', 'Man'], ['female', 'Woman']]),
          field(p, 'doing', 'What they are doing', 'sel', DOING.map(([k, l]) => [k, l])),
          field(p, 'model', 'Their look (optional)', 'asset:ped', 'Empty: an ordinary local'))))),
    w.cast.length < 6 ? h('div', { class: 'row' }, Object.entries(ROLES).map(([k, r]) => btn('+ ' + r.label, () => { wPerson(w, k); changed(true); }, 'small'))) : help('Six people is the most.'));
}

function wTruths() {
  const w = S.w;
  const SU = w.cast;
  return h('div', {}, h('h2', {}, 'What really happened?'),
    help('Each version is one possible truth behind the same call. A call picks one at random, and the officer has to work out which. Two or three versions make a good callout.'),
    w.truths.map((t, i) => h('div', { class: 'card flat wtruth' },
      h('div', { class: 'head' }, h('div', { class: 't' }, h('b', {}, `Version ${i + 1}`), h('span', { class: 'muted' }, t.name)),
        btn('Copy', () => { const c = clone(t); c.id = wid('t', w.truths.map((x) => x.id)); c.name = t.name + ' (copy)'; w.truths.splice(i + 1, 0, c); changed(true); }, 'small'),
        w.truths.length > 1 ? icon('✕', () => { w.truths.splice(i, 1); changed(true); }, 'Remove this version') : null),
      h('div', { class: 'body' },
        h('div', { class: 'grid' }, field(t, 'name', 'In a few words', 'text', 'e.g. He really stole it'),
          field(t, 'often', 'How often', 'sel', OFTEN.map(([v, l]) => [String(v), l])),
          field(t, 'mdt', 'For the MDT report (optional)', 'text', 'e.g. Shoplifting: stolen razor blades.')),
        SU.map((p) => {
          const r = t.roles[p.id] = t.roles[p.id] || wRoleIn(p.role);
          return h('div', { class: 'wrole' }, h('div', { class: 'who' }, p.label),
            h('div', { class: 'grid' }, field(r, 'truth', 'The truth about them', 'sel', TRUTHS), field(r, 'act', 'When police arrive, they...', 'sel', ACTS)),
            h('div', { class: 'f wide' }, h('span', {}, 'A search finds (optional)'), strings(r.finds = arr(r.finds), 'e.g. Bag of pills', 'Something they carry')));
        })))),
    btn('+ Another version', () => { wTruth(w, ''); changed(true); }, 'go'));
}

function wTalk() {
  const w = S.w;
  S.wt = Math.min(S.wt || 0, w.truths.length - 1);
  const t = w.truths[S.wt];
  return h('div', {}, h('h2', {}, 'What do they say?'),
    help('The questions officers can ask each person, and their answers in each version. Questions are the same in every version: only the answers change.'),
    h('div', { class: 'chips big', role: 'tablist', 'aria-label': 'Version' }, w.truths.map((x, i) => h('button', { type: 'button', role: 'tab', class: 'chip' + (i === S.wt ? ' on' : ''),
      'aria-selected': i === S.wt ? 'true' : 'false', onclick: () => { S.wt = i; render(); } }, x.name || `Version ${i + 1}`))),
    w.cast.map((p) => {
      const asks = w.asks[p.id] = arr(w.asks[p.id]);
      const r = t.roles[p.id] = t.roles[p.id] || wRoleIn(p.role);
      return h('div', { class: 'card flat' }, h('div', { class: 'head' }, h('div', { class: 't' }, h('b', {}, p.label), h('span', { class: 'muted' }, ROLES[p.role].label))),
        h('div', { class: 'body' }, asks.map((q, qi) => {
          const a = r.says[q.id] = r.says[q.id] || { text: '' };
          const lying = a.lie !== undefined;
          return h('div', { class: 'qa' },
            h('div', { class: 'q' }, h('span', { class: 'who' }, 'Officer:'), h('input', { type: 'text', value: q.label, 'aria-label': 'The question', placeholder: 'The question',
              oninput: (e) => { q.label = e.target.value; changed(false); } }),
            icon('✕', () => { asks.splice(qi, 1); for (const x of w.truths) delete (x.roles[p.id] || { says: {} }).says[q.id]; changed(true); }, 'Remove this question')),
            lying ? h('div', { class: 'a' }, h('span', { class: 'who' }, 'First:'), h('div', { class: 'grow' }, h('textarea', { rows: 2, placeholder: 'The lie, e.g. What store? I have not been in any store.',
              'aria-label': 'What they say first', oninput: (e) => { a.lie = e.target.value; changed(false); } }, a.lie || ''))) : null,
            h('div', { class: 'a' }, h('span', { class: 'who' }, lying ? 'Pressed:' : p.label + ':'), h('div', { class: 'grow' }, h('textarea', { rows: 2,
              placeholder: lying ? 'The truth, when asked again, e.g. ...Alright, I took it.' : 'What they say', 'aria-label': 'Their answer',
              oninput: (e) => { a.text = e.target.value; changed(false); } }, a.text || ''),
            h('label', { class: 'f check small' }, h('input', { type: 'checkbox', checked: lying, onchange: (e) => { if (e.target.checked) a.lie = ''; else delete a.lie; changed(true); } }),
              h('span', {}, 'Lies at first, admits it when asked again')))));
        }), btn('+ Question for ' + p.label, () => {
          const ids = asks.map((q) => q.id);
          let n = asks.length + 1;
          while (ids.includes('c_q' + n)) n++;
          asks.push({ id: 'c_q' + n, label: '' });
          changed(true);
        }, 'small add')));
    }));
}

function wFinds() {
  const w = S.w;
  return h('div', {}, h('h2', {}, 'Anything to find? (optional)'),
    help('Something officers can look at: a dropped bag, a broken window, CCTV. What it shows can change with the version, or it can be missing from a version.'),
    w.finds.map((k, i) => h('div', { class: 'card flat' }, h('div', { class: 'head' }, h('div', { class: 't' }, h('b', {}, k.label || 'Something to find')),
      icon('✕', () => { w.finds.splice(i, 1); for (const t of w.truths) delete t.show[k.id]; changed(true); }, 'Remove')),
    h('div', { class: 'body' }, h('div', { class: 'grid' }, field(k, 'label', 'What is it?', 'text', 'e.g. Dropped bag'),
      field(k, 'prop', 'An object on the ground (optional)', 'asset:prop', 'Empty: nothing to see, just a spot')),
    w.truths.map((t) => h('div', { class: 'f wide' }, h('span', {}, `In "${t.name || 'this version'}", looking at it shows (empty: not there)`),
      h('textarea', { rows: 2, placeholder: 'e.g. Razor blades, security tags still on.', oninput: (e) => { t.show[k.id] = e.target.value; changed(false); } }, t.show[k.id] || '')))))),
    btn('+ Something to find', () => { w.finds.push({ id: wid('k', w.finds.map((x) => x.id)), label: '', prop: '' }); changed(true); }, 'go'));
}

function wWhere() {
  const w = S.w;
  const pts = wPoints(w);
  return h('div', {}, h('h2', {}, 'Where does it happen?'),
    help('A place is a spot for each person and thing. Place a few around the map: each call happens at one near the officer.'),
    h('div', { class: 'tiles two' },
      h('button', { type: 'button', class: 'tile', onclick: () => wPlace(null) }, h('b', {}, 'Walk it out'), h('span', {}, `Stand on each of the ${pts.length} spots in game and press E. Best for real calls.`)),
      h('button', { type: 'button', class: 'tile', onclick: () => wAround() }, h('b', {}, 'Use where I\'m standing'), h('span', {}, 'Puts everyone around you in one go. Quick, for testing.'))),
    h('h3', {}, 'The spots'), h('ol', { class: 'spots' }, pts.map((p) => h('li', {}, p.text))),
    w.where.length ? h('h3', {}, 'Places') : null,
    w.where.map((l, i) => {
      const missing = pts.some((p) => !(l.points || {})[p.name]);
      return h('div', { class: 'card flat' }, h('div', { class: 'head' }, h('div', { class: 't' }, h('b', {}, `${i + 1}. ${l.street || 'Unknown'}`),
        missing ? h('span', { class: 'tag warn' }, 'needs placing again') : null),
      btn('Go there', () => { const f = (l.points || {})[pts[0].name] || Object.values(l.points || {})[0]; if (f) post('goto', { at: f }); }, 'small'),
      btn('Place again', () => wPlace(i), 'small'), icon('✕', () => { w.where.splice(i, 1); changed(true); }, 'Remove this place')));
    }));
}

async function wPlace(i) {
  const r = await post('place', { points: wPoints(S.w) });
  if (!r || !r.ok) return toast('Placing cancelled: nothing changed.');
  if (i === null) S.w.where.push(r.location); else S.w.where[i] = r.location;
  toast('Place set. Save to keep it.');
  changed(true);
}
async function wAround() {
  const r = await post('around', { points: wPoints(S.w).map((p) => p.name) });
  if (!r || !r.ok) return toast(r && r.why ? r.why : 'Could not read where you are.', true);
  S.w.where.push(r.location);
  toast('Everyone placed around you. Save, then Test.');
  changed(true);
}

function wReview() {
  const w = S.w;
  const issues = wProblems(w);
  const name = (pid) => (w.cast.find((p) => p.id === pid) || {}).label || '?';
  const act = (k) => (ACTS.find(([x]) => x === k) || [0, k])[1].toLowerCase();
  const truth = (k) => (TRUTHS.find(([x]) => x === k) || [0, k])[1].split(':')[0].toLowerCase();
  const edit = (step) => h('button', { type: 'button', class: 'link', onclick: () => { S.wstep = step; render(); } }, 'Edit');
  return h('div', {}, h('h2', {}, 'Check it, then test it'),
    issues.length ? h('ul', { class: 'wissues' }, issues.map(([s, t]) => h('li', {}, t, ' ', edit(s)))) : h('p', { class: 'ok' }, 'Everything needed is there.'),
    h('div', { class: 'story' },
      h('p', {}, h('b', {}, w.name || 'This call'), ` (${['', 'urgent', 'normal', 'routine'][Number(w.priority) || 2]}). The caller says: "${(w.reports.find((r) => (r || '').trim()) || '...')}" `, edit('call')),
      h('p', {}, 'There: ', w.cast.map((p) => `${p.label} (${ROLES[p.role].label.toLowerCase()})`).join(', '), '. ', edit('people')),
      w.truths.map((t, i) => h('p', {}, h('b', {}, `Version ${i + 1}, ${t.name || 'unnamed'}: `),
        w.cast.filter((p) => ROLES[p.role].suspect || (t.roles[p.id] || {}).act !== 'calm').map((p) => {
          const r = t.roles[p.id] || {};
          return `${name(p.id)} is ${truth(r.truth)} and ${act(r.act)}${arr(r.finds).filter(Boolean).length ? ', carrying ' + arr(r.finds).filter(Boolean).join(', ') : ''}. `;
        }), edit('truths'))),
      h('p', {}, `Things to find: ${w.finds.length ? w.finds.map((k) => k.label).join(', ') : 'none'}. `, edit('finds')),
      h('p', {}, `Places: ${w.where.length || 'none yet'}. `, edit('where'))),
    h('div', { class: 'row', style: 'margin-top: 14px' }, btn('Save', () => wSave(), 'go'), btn('Save and test', () => wSaveTest()),
      w.truths.length > 1 ? dropdown([['', 'Any version']].concat(w.truths.map((t, i) => [wStoryIds(w)[i], t.name || `Version ${i + 1}`])), S.testStory, (v) => { S.testStory = v; render(); }, 'Version to test') : null),
    help('Test starts the call near you: be on duty as police.'));
}

function wStoryIds(w) { return wCompile(w, 'x').stories.map((s) => s.id); }

// Built into a doc and saved with the expert editor's save (the server checks it and writes the Lua).
async function wSave() {
  const hard = wProblems(S.w).filter(([s]) => s !== 'where');
  if (hard.length) { toast(hard[0][1], true); return false; }
  if (!S.wid) {
    const taken = arr(S.list && S.list.packs).flatMap((p) => p.callouts.map((c) => c.id));
    S.wid = unique(S.w.name, taken);
    if (S.wid.startsWith('c_')) S.wid = 'x' + S.wid;
  }
  S.doc = wCompile(S.w, S.wid);
  const ok = await save(false);
  if (ok) S.wnew = false;
  render();
  return ok;
}
async function wSaveTest() {
  if (!S.w.where.length) return toast('Place it somewhere first (Where).', true);
  if (!(await wSave())) return;
  testFrom({ pack: S.pack, res: S.res, file: S.file, id: S.wid, story: S.testStory });
}

function startWizard(pack) {
  Object.assign(S, { view: 'wizard', pack, res: null, file: null, w: wBlank(), wid: null, was: null, wnew: true, wstep: 'start', wt: 0, doc: null, dirty: true });
  render();
}
