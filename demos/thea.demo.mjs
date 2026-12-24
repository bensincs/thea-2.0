// Everything Thea does and how she works. See demos/README.md for how the clips and voices are made.
import { VOICES } from './voices.mjs';
const clip = (name, options = {}) => ({ clip: { file: `demos/clips/${name}.mp4`, ...options } });
const maya = (say, name = 'pop-listening', options) => ({ speaker: 'maya', say, ...clip(name, options) });
/** Thea's own recorded answers. The words are what she really said. */
const thea = (say, name) => ({ speaker: 'thea', say, ...clip(name) });

export default {
  name: 'thea',
  transition: 'fade',
  rate: '0%',
  viewport: { width: 1440, height: 900 },
  frame: { accent: '#a082ff', background: '#0d0b1a' },
  text: { theme: 'dark', accent: '#b79cff' },
  sketch: { theme: 'dark', background: '#0f0d1c', colors: { accent: '#b79cff' } },
  terminal: { cwd: '.', title: 'zsh — thea' },
  code: { root: '.' },
  pronounce: { Vikunja: 'Vikoonya', SQLite: 'sequel light', Baileys: 'Bailey\'s', 'finish_job': 'finish job', 'evolve_self': 'evolve self' },
  personas: {
    maya: { name: 'Maya', role: 'Runs Blue Kiln, a pottery shop', voice: VOICES.maya, color: '#ffc53d' },
    tom: { name: 'Tom', role: 'Maya\'s brother, in the meeting', voice: VOICES.tom, color: '#4fd36b' },
    thea: { name: 'Thea', role: 'Her real voice', voice: VOICES.thea, color: '#a082ff' },
  },
  intro: { title: 'Thea', subtitle: 'Everything she does, and how she works', say: 'This is Thea. She is a personal assistant you talk to, and she gets things done.' },
  outro: { title: 'Say hello to Thea', subtitle: 'Your assistant, on your own server', say: 'That is Thea. All of her. Now, press Talk.' },
  diagram: {
    theme: 'dark', title: 'How Thea fits together',
    nodes: {
      apps: { icon: 'laptop', label: 'Mac and iPhone', at: [0, 0.6] }, wa: { icon: 'internet', label: 'WhatsApp', at: [1.5, 2.4] },
      live: { icon: 'openai', label: 'GPT Live', sub: 'Microsoft Foundry', at: [0, 2.4] }, server: { icon: 'server', label: 'Thea\'s server', at: [1.5, 0.6] },
      brain: { icon: 'bot-services', label: 'Brain', sub: 'Pi, GitHub Copilot', at: [2.7, 0] }, db: { icon: 'database', label: 'Memory', sub: 'SQLite', at: [2.7, 1.2] },
      board: { icon: 'code', label: 'Job board', at: [3.9, 0] }, workers: { icon: 'server', label: 'Workers', sub: 'Pi, in Rex', at: [5.1, 0] }, backup: { icon: 'storage-accounts', label: 'Backups', sub: 'encrypted', at: [5.1, 2.4] },
    },
    groups: { yours: { kind: 'group', label: 'Your own server', contains: ['server', 'brain', 'db', 'board', 'workers'] } },
    edges: [
      { from: 'apps', to: 'live', label: 'voice', both: true }, { from: 'apps', to: 'server', label: 'Tailscale', both: true }, { from: 'wa', to: 'server', both: true },
      { from: 'live', to: 'server', label: 'requests', both: true }, { from: 'server', to: 'brain', both: true }, { from: 'server', to: 'db', both: true }, { from: 'brain', to: 'board', both: true }, { from: 'board', to: 'workers', both: true }, { from: 'db', to: 'backup', label: 'every night', style: 'dashed' },
    ],
  },
  steps: [
    // ---------------------------------------------------------------- hello
    { chapter: 'hello', ...maya('Hi Thea. Could you introduce yourself, in one sentence?', 'her-listening') },
    thea('I’m Thea, your quietly capable assistant—here to help Blue Kiln and you keep things moving without a lot of fuss.', 'her-hello'),
    { say: 'That was a real call, and that is her real voice.', ...clip('her-listening', { start: 4 }) },
    { say: 'What you are about to see is the real app too. Only the data is made up, for Maya, who runs a small pottery shop called Blue Kiln.', ...clip('tour') },
    { say: 'We will go through every page, every setting, and exactly how she works underneath.', text: { title: 'In this film', list: ['Talking to her', 'Jobs, reminders and memory', 'Her whiteboard, and how she looks', 'Phone, WhatsApp and meetings', 'Your webcam', 'Every setting', 'How she changes herself'] }, caption: false },

    // ---------------------------------------------------------------- two minds
    { chapter: 'two-minds', say: 'First, the big idea. Thea is two minds working together.', sketch: [{ title: 'Two minds' }, { box: 'Voice', id: 'voice', at: [430, 380], w: 360, h: 150, color: 'accent' }, { box: 'Brain', id: 'brain', at: [1170, 380], w: 360, h: 150, color: 'green' }] },
    { say: 'The voice is GPT Live. It listens and speaks in real time, and it answers small talk and general questions by itself.', sketch: [{ text: 'GPT Live', at: [430, 520], size: 34, color: 'muted' }, { text: 'hears, speaks, chats', at: [430, 580], size: 34 }] },
    { say: 'The brain is a full agent. It has a command line, your files, the web, and whatever other tools you have connected.', sketch: [{ text: 'an agent called Pi', at: [1170, 520], size: 34, color: 'muted' }, { text: 'thinks, and does things', at: [1170, 580], size: 34 }] },
    { say: 'Anything about your own work, or anything that changes something, the voice hands to the brain.', sketch: [{ arrow: ['voice', 'brain'], id: 'ask', curve: 60, color: 'yellow' }, { text: 'please do this', at: [800, 300], size: 32, color: 'yellow' }] },
    { say: 'And here is the rule that matters most. The voice may only say something is done after the brain has confirmed it.', sketch: [{ arrow: [[985, 440], [615, 440]], color: 'green' }, { text: 'done. really.', at: [800, 490], size: 32, color: 'green' }] },

    // ---------------------------------------------------------------- moods
    { chapter: 'moods', say: 'She always shows you what she is doing. Asleep means she cannot hear you. Then there is listening, thinking, talking, and happy.', ...clip('her-moods') },
    { say: 'She is drawn in real three D, the same way everywhere: in the app, on your webcam, and on your phone.', ...clip('her-listening', { start: 2 }) },

    // ---------------------------------------------------------------- talking
    { chapter: 'talking', say: 'On the Mac she lives in the menu bar. Click her and press Talk. Or press Control, Option, T, from anywhere.', ...clip('pop-start') },
    { persona: 'maya', ...maya('Morning Thea. How are my jobs doing?') },
    thea('Let me check the board. The link check’s at thirty-eight of fifty-two pages, with one broken link so far. The invoice export needs your call: forty-one invoices were refunded. Include them, or leave them out?', 'pop-jobs'),
    maya('Leave the refunds out, please.'),
    thea('Got it, leaving refunds out. The export is running again now.', 'pop-refunds'),
    { say: 'Behind that short answer, her brain passed Maya\'s decision to the worker that was waiting for it.', ...clip('pop-working') },
    { say: 'While she works, the pop-up says so. Stop ends the work itself. Simply talking over her only ends the talking.' },
    maya('And remind me to call the printer at four.'),
    thea('Setting that reminder. Done—four this afternoon to call the printer about the labels.', 'pop-printer'),
    maya('What would be a good name for a deep blue glaze?', 'her-listening'),
    thea('Midnight Tide. Deep, a little mysterious, and nicely at home at Blue Kiln.', 'her-glaze'),
    { say: 'Notice she knew the shop\'s name. She remembers. We will come to that.', ...clip('her-listening', { start: 3 }) },
    { say: 'Mute with one click, or the same shortcut. She falls asleep while you are muted, so one glance tells you she cannot hear.', ...clip('pop-mute') },
    { say: 'You can also show her something: your camera, or your screen. Then just ask about what she can see. The last button hangs up.', ...clip('pop-share') },

    // ---------------------------------------------------------------- call rules
    { chapter: 'call-rules', say: 'A few things about calls that are good to know.', sketch: [{ title: 'Good to know about calls' }] },
    { say: 'Interrupt her whenever you like. She stops talking, but keeps working. Correct yourself, and she changes course.', sketch: [{ text: 'Interrupting stops the talking, not the work', at: [800, 240], size: 40, color: 'accent' }] },
    { say: 'She hangs up by herself after two minutes of silence. In a meeting, she waits fifteen.', sketch: [{ text: '2 quiet minutes, and she hangs up', at: [800, 340], size: 40 }] },
    { say: 'Long calls quietly refresh every fifteen minutes. If an answer was on its way, you still hear it.', sketch: [{ text: 'Long calls refresh themselves', at: [800, 440], size: 40 }] },
    { say: 'There is only ever one call, whichever device it is on. And the service allows about one new call a minute.', sketch: [{ text: 'One call at a time, about one new call a minute', at: [800, 540], size: 40 }] },
    { say: 'And pictures from your camera or screen only ever go to her voice. They are never stored, and never reach the brain.', sketch: [{ text: 'What she sees is never stored', at: [800, 640], size: 40, color: 'green' }] },

    // ---------------------------------------------------------------- one request
    { chapter: 'one-request', say: 'Let us follow one request, from start to finish. Maya says: get the invoices exported, and tell me when it is done.', diagram: { show: ['apps', 'live', 'server'] } },
    { say: 'Her voice goes straight to GPT Live. The server set that call up, so no key ever reaches the app.', diagram: { show: ['apps->live', 'apps->server', 'live->server'], flow: 'apps->live' } },
    { say: 'GPT Live hears that this is real work, and hands it to the server.', diagram: { flow: 'live->server' } },
    { say: 'The server waits a moment, in case she is still talking. Then it writes the request down with its own number, so it can never run twice.', diagram: { show: ['db', 'server->db'], flow: 'server->db', highlight: 'db' } },
    { say: 'The brain gets the new words, and decides. Something quick, it does itself. This will take a while, so it makes a job.', diagram: { show: ['brain', 'server->brain', 'board', 'brain->board'], flow: 'server->brain->board' } },
    { say: 'A worker picks it up: a separate agent, in its own terminal. If it gets stuck it asks Thea, not Maya.', diagram: { show: ['workers', 'board->workers'], flow: 'board->workers' } },
    { say: 'When it has finished, the news travels all the way back. Thea checks the result, and tells Maya at the next pause.', diagram: { flow: 'workers->board->brain->server->live->apps' } },

    // ---------------------------------------------------------------- today
    { chapter: 'today', say: 'Now the app, page by page. Today is where you start. What needs you, what she is working on, what is coming up, and what is finished.', ...clip('today-all') },
    { say: 'When a job has a question, you can answer it right here. Type it, and send. The job carries straight on.', ...clip('today-answer') },
    { say: 'Click any job to see exactly what was asked, where it is working, and the latest news. It updates while you watch. You can also cancel it here.', ...clip('today-job') },
    { say: 'If a job fails, a Try again button appears. If something needs your approval, there is an Approve button instead.', ...clip('today-close') },
    { say: 'Finished jobs keep their results. Show all of them, or open one to read it.', ...clip('today-finished') },
    { say: 'And at the bottom, one switch pauses everything she does by herself.' },

    // ---------------------------------------------------------------- jobs
    { chapter: 'jobs', say: 'So what is a job? It is a card on a board, with four columns.', sketch: [{ title: 'Jobs' }, { box: 'Ready', id: 'ready', at: [230, 220], w: 280, h: 80, size: 36 }, { box: 'Running', id: 'running', at: [610, 220], w: 280, h: 80, size: 36, color: 'accent' }, { box: 'Needs you', id: 'needs', at: [990, 220], w: 280, h: 80, size: 36, color: 'orange' }, { box: 'Done', id: 'done', at: [1370, 220], w: 280, h: 80, size: 36, color: 'green' }] },
    { say: 'Up to two run at the same time. You can allow up to four.', sketch: [{ box: 'Check links', id: 'a', at: [230, 350], w: 240, h: 70, size: 28, fill: '#2b2450' }, { box: 'Alt text', id: 'b', at: [230, 440], w: 240, h: 70, size: 28, fill: '#2b2450' }, { move: 'a', to: [610, 350] }, { move: 'b', to: [610, 440] }] },
    { say: 'A question moves the card to Needs you. An answer sends it back.', sketch: [{ move: 'b', to: [990, 350] }, { move: 'b', to: [610, 440] }] },
    { say: 'And only one thing moves a card to Done: the worker itself saying it has finished, with a result.', sketch: [{ move: 'a', to: [1370, 350] }, { note: 'finish_job', at: 'a', side: 'below' }] },
    { say: 'Here is that rule in the code. The job must be active, its subtasks finished, and no question left open.', code: { file: 'packages/jobs/src/index.ts', lines: [130, 134] } },
    { say: 'A worker is an ordinary agent in an ordinary terminal. You can open it, watch it, or take over.', sketch: [{ title: 'A worker' }, { box: '', id: 'win', at: [800, 420], w: 900, h: 440, color: 'muted' }, { text: 'Export invoices for the accountant', at: [800, 250], size: 32, color: 'accent' }, { text: '> leave refunds out', at: [800, 360], size: 34, color: 'yellow' }, { text: 'reading invoices/2026…', at: [800, 440], size: 32, color: 'muted' }, { text: 'writing invoices.xlsx', at: [800, 510], size: 32, color: 'green' }] },
    { say: 'Workers edit, test, and save their work. They can split a job into smaller ones. But they do not publish anything unless that was the job.', text: { title: 'What workers do', list: ['Work in the folder you name', 'Edit, test and commit', 'Split a job: five parts, one level deep', 'Never publish unless that is the job'] }, caption: false },

    // ---------------------------------------------------------------- by herself
    { chapter: 'by-herself', say: 'You do not have to manage any of this. Thea is the boss of her workers.', sketch: [{ title: 'Working by herself' }, { box: 'Job changes', id: 'job', at: [300, 360], w: 330, h: 110, size: 36 }, { box: 'Inbox', id: 'inbox', at: [800, 360], w: 260, h: 110, size: 36, color: 'yellow' }, { box: 'Thea', id: 'thea', at: [1290, 360], w: 260, h: 110, size: 36, color: 'accent' }] },
    { say: 'Every change to a job goes into an inbox, saved in the same instant as the change itself. So nothing is ever missed.', sketch: [{ arrow: ['job', 'inbox'] }, { note: 'saved together', at: 'inbox', side: 'below' }] },
    { say: 'She wakes up, even if no app is open. She reads the latest, and decides: approve, answer, check, try again, or tell you.', sketch: [{ arrow: ['inbox', 'thea'] }, { text: 'approve · answer · check · retry · tell you', at: [800, 620], size: 36 }] },
    { say: 'There are limits. A hundred and twenty times an hour at most, and three tries for each job. You can change how often.', text: { stats: [{ value: '120', label: 'times an hour, at most' }, { value: '3', label: 'tries for each job', accent: true }], title: 'Sensible limits' } },
    { say: 'If she was cut off half way, she first looks at what really happened. She never just runs a command again and hopes.', text: 'She looks first. She never *blindly* repeats.', caption: false },

    // ---------------------------------------------------------------- reminders
    { chapter: 'reminders', say: 'Reminders and schedules live on Today as well. Some happen once. Some repeat. And some are tasks: every weekday at eight, she finds out what sold yesterday, and tells you.', ...clip('today-coming') },
    { say: 'Just say it: remind me at four. Every Friday. Every weekday at eight. To cancel, ask her, or press the cross.' },
    { say: 'When one is due, she says it aloud if you are on a call. If not, you get it on WhatsApp, and as a notification on your Mac.', sketch: [{ title: 'When a reminder is due' }, { box: 'On a call?', id: 'q', at: [380, 380], w: 320, h: 120, size: 38, shape: 'ellipse', color: 'yellow' }, { box: 'She says it', id: 'say', at: [1150, 260], w: 420, h: 100, size: 38, color: 'green' }, { box: 'WhatsApp and Mac', id: 'msg', at: [1150, 520], w: 420, h: 100, size: 38, color: 'blue' }, { arrow: ['q', 'say'], curve: -30 }, { arrow: ['q', 'msg'], curve: 30 }] },
    { say: 'If neither can reach you, she waits. Each one is delivered exactly once, and times follow you when you travel.' },

    // ---------------------------------------------------------------- conversation
    { chapter: 'conversation', say: 'The Conversation page has everything you have both said, on every device, day by day.', ...clip('conversation') },
    { say: 'In meetings, other people\'s words are here too, marked as someone else, never as you.' },

    // ---------------------------------------------------------------- memory
    { chapter: 'memory', persona: 'maya', ...maya('Remember that I prefer morning meetings.') },
    thea('I’ll remember that. Saved.', 'pop-remember'),
    { say: 'Everything she knows about you is on the Memory page. At the top, what she calls you. A brand new Thea simply asks.', ...clip('memory-name') },
    { say: 'Below, what she remembers: about you, what you prefer, people, and projects. And there is the one Maya just asked for.', ...clip('memory-list') },
    { say: 'One click, and she forgets something. It leaves her notes, but not your old conversations.', ...clip('memory-forget') },
    { say: 'You can also add something yourself. She can keep three hundred of these, and see them every time you speak.', ...clip('memory-add') },
    { say: 'And this is her soul: her personality, in plain words. Edit it, and Save and Undo appear. It changes how she talks, never what she is allowed to do.', ...clip('memory-soul') },
    { say: 'She only learns while she is talking with you. A website, a file, or a finished job can never teach her anything. The memory tools simply refuse.', code: { file: 'packages/tools/src/memory.ts', lines: [15, 15] } },

    // ---------------------------------------------------------------- whiteboard
    { chapter: 'whiteboard', persona: 'maya', ...maya('Can you draw how an order moves through the shop?') },
    thea('I’ll put a simple flow on the whiteboard. It’s on the whiteboard.', 'pop-draw'),
    { say: 'Thea has her own whiteboard. It is always there, and it keeps what is on it. She says what connects to what, and the layout is worked out for her.', ...clip('board-diagram') },
    { say: 'Ask for a change, add gift wrapping, and only that changes. The rest keeps the same hand-drawn lines.', ...clip('board-change') },
    { say: 'She makes lists too, with boxes to tick. Tell her what is done, and she ticks it off.', ...clip('board-list'), pause: 1700 },
    { say: 'Tables, for comparing things.', ...clip('board-table'), pause: 1900 },
    { say: 'Bar charts, for numbers.', ...clip('board-bars'), pause: 2100 },
    { say: 'And simple pictures, drawn freehand.', ...clip('board-picture'), pause: 2000 },
    { say: 'It is all made with Excalidraw. Save it as a picture, or as an Excalidraw file you can keep editing. Or wipe it clean.', ...clip('board-save') },
    { say: 'She has thousands of icons, and product logos. Add your own folder of icons, such as the official Azure set, and she uses those as well.', text: { stats: [{ value: '2,200+', label: 'general icons' }, { value: 'Logos', label: 'for products', accent: true }, { value: 'Yours', label: 'any folder of SVGs' }], title: 'Icons she can draw' } },

    // ---------------------------------------------------------------- appearance
    { chapter: 'appearance', say: 'On the Appearance page you choose her colour. Pick one of nine, or any colour at all. The whole app changes to match.', ...clip('look-colour'), pause: 2400 },
    { say: 'Change the size of her head, from small to big. Her height stays the same.', ...clip('look-head'), pause: 900 },
    { say: 'And see how she looks in each mood: thinking, happy, and fast asleep.', ...clip('look-moods'), pause: 1500 },
    { say: 'Her look is kept on the server, so she is the same everywhere. You can also just ask her to change it.', ...clip('her-colours') },
    { say: 'The app itself can be light. It can be dark. Or it can simply follow your Mac.', ...clip('look-theme'), pause: 2000 },
    { say: 'Keep her moving animates her even if your Mac reduces motion. And one more switch puts her on your desktop, at any size.', ...clip('look-desktop'), pause: 800 },
    { say: 'There she floats above your windows. Click to talk or mute, drag to move her, right-click for more.', ...clip('desktop') },
    { say: 'Even the app icon wears her colour. On the Mac, any colour. On iPhone, the closest of nine, each in light, dark and tinted.', ...clip('icons') },

    // ---------------------------------------------------------------- phone
    { chapter: 'phone', say: 'The iPhone app is made for one thing: talking. One tap, and you are on a call.', ...clip('phone-ready') },
    { say: 'Mute, camera, and end. Keep talking with the phone locked in your pocket. The camera turns off when you leave the app, and you can flip it to show her what is in front of you.', ...clip('phone-call') },
    { say: 'If she is already talking to you on your Mac, the phone says so. Continue here moves the call across. Nothing takes it without that button.', ...clip('phone-elsewhere') },
    { say: 'The old call is ended and confirmed first, then the new one starts. She will not move out of a meeting.' },
    { say: 'Behind the gear are her address, sign-in, and light or dark.', ...clip('phone-themes') },
    { say: 'When her colour changes, so does the icon. iPhones always announce that.', ...clip('phone-icon') },
    { say: 'You can also put her on the Action Button, or ask Siri: talk to Thea.', ...clip('phone-calls') },

    // ---------------------------------------------------------------- whatsapp
    { chapter: 'whatsapp', say: 'Away from both? Message her on WhatsApp. It is the same Thea, with the same memory.', ...clip('wa-on') },
    { say: 'To set it up, switch it on, and show the code. Then scan it with the phone she will use. A spare number is best, because this connection is not official.', ...clip('wa-pair') },
    { say: 'Then choose who may message her. Be careful here. Anyone on this list can tell her to do anything you can. Everyone else is ignored.', ...clip('wa-numbers') },
    { say: 'She reads new, direct text messages only. No groups, no photos, no old messages.', sketch: [{ title: 'On WhatsApp' }, { text: 'Direct messages', at: [520, 280], size: 40 }, { tick: [240, 280], color: 'green' }, { text: 'Groups, photos, history', at: [600, 380], size: 40 }, { cross: [240, 380], color: 'red' }] },
    { say: 'Every message is written down first, so a restart loses nothing. And if she cannot tell whether a reply was sent, she says so, rather than send it twice.', sketch: [{ text: 'Nothing lost, nothing sent twice', at: [670, 480], size: 40 }, { tick: [240, 480], color: 'green' }] },
    { say: 'Send slash stop, and she stops working.', sketch: [{ text: '/stop', at: [360, 590], size: 44, color: 'yellow' }] },

    // ---------------------------------------------------------------- sound
    { chapter: 'sound', say: 'The Sound page. Choose the microphone she hears you on, and the speaker she uses. Or leave both the same as your Mac.', ...clip('sound-devices') },
    { say: 'Meeting mode can be switched on here, at any time. More on that in a moment.', ...clip('sound-meeting') },
    { say: 'This switch brings her into other apps, such as Teams and Zoom. It asks for your password once, and adds two new devices to your Mac.', ...clip('sound-apps') },
    { say: 'And there are two shortcuts that work anywhere. One talks and mutes. The other hides her voice from everyone else in a meeting.', ...clip('sound-keys') },

    // ---------------------------------------------------------------- meetings
    { chapter: 'meetings', say: 'So how does she join a meeting? With a microphone and a speaker of her own.', sketch: [{ title: 'Joining a meeting' }, { box: 'You', id: 'you', at: [260, 330], w: 230, h: 100, size: 38, color: 'yellow' }, { box: 'Thea', id: 'thea', at: [800, 520], w: 260, h: 110, size: 40, color: 'accent' }, { box: 'Teams or Zoom', id: 'app', at: [1330, 330], w: 330, h: 100, size: 36, color: 'blue' }] },
    { say: 'Thea Mic is your microphone with her voice mixed in. Choose it as the microphone in your meeting app.', sketch: [{ arrow: [[380, 300], [1160, 300]], color: 'yellow' }, { text: 'Thea Mic: you, plus her', at: [770, 250], size: 32, color: 'yellow' }] },
    { say: 'Thea Speaker plays the meeting to you, and lets her listen as well.', sketch: [{ arrow: [[1160, 370], [380, 370]], color: 'blue' }, { text: 'Thea Speaker', at: [560, 415], size: 32, color: 'blue' }, { arrow: [[800, 375], [800, 460]], color: 'blue' }] },
    { say: 'When another app starts using them, Meeting mode turns on by itself. From then on, she stays quiet.', ...clip('pop-meeting') },
    { speaker: 'tom', say: 'I think we should open the shop on the ninth. The photos are nearly done, and I can finish the last ones on Monday.', ...clip('room-her') },
    { say: 'That was played to the real Thea in Meeting mode. She did not say a word, because nobody was talking to her.' },
    { speaker: 'tom', say: 'Thea, how do you say "blue mug" in Italian? We want it for the tourist labels.', ...clip('room-her') },
    thea('Tazza blu.', 'room-her'),
    { say: 'Say her name, and she answers, briefly. For a little while after that, you can follow up without her name.', ...clip('room-her', { start: 2 }) },
    { say: 'She answers anyone\'s general questions. But only you can make her do something, or look into your own things.', text: 'Anyone can ask. Only *you* can give orders.', caption: false },
    { say: 'How does she know it is you? Not by recognising your voice. Your microphone and the meeting reach her separately. If the meeting was silent, it was you.', sketch: [{ title: 'Who said that?' }, { box: 'Your microphone', id: 'mic', at: [380, 290], w: 400, h: 100, size: 36, color: 'yellow' }, { box: 'Everyone else', id: 'rest', at: [380, 500], w: 400, h: 100, size: 36, color: 'blue' }, { box: 'Maya: may give orders', id: 'yes', at: [1160, 290], w: 480, h: 100, size: 36, color: 'green' }, { box: 'someone: just talking', id: 'no', at: [1160, 500], w: 480, h: 100, size: 36, color: 'muted' }, { arrow: ['mic', 'yes'] }, { arrow: ['rest', 'no'] }] },
    { say: 'Here is that decision on the server. If there is any doubt, or people talk over each other, it is not treated as you.', code: { file: 'packages/voice/src/meeting.ts', lines: [48, 51], zoom: true } },
    { say: 'So wear headphones. If the meeting plays out loud into your microphone, other people start to sound like you.', text: { headline: 'Wear *headphones*.', sub: 'Otherwise the meeting reaches your microphone, and sounds like you' }, caption: false },
    { say: 'And she keeps your secrets. In a meeting she is told your name, and nothing else. No memories, no history, and job news waits until later.', text: { title: 'In a meeting, she keeps back', list: ['Your memories', 'Your past conversations', 'News about your jobs'] }, caption: false },

    // ---------------------------------------------------------------- camera
    { chapter: 'camera', say: 'People can see her, too. Thea Camera is a webcam you can choose in any app. It shows you, with her standing in your room.', ...clip('room-her') },
    { say: 'This is the Camera page. The big picture is what other people see. It starts as an empty room, so opening the page never turns your webcam on. Show me does that.', ...clip('cam-empty') },
    { say: 'Click anything in the picture to choose it, and drag it where you want it. A little closer. And back again.', ...clip('cam-drag'), pause: 1400 },
    { say: 'Or press Auto fit to room. She works out the angle of your webcam from the picture, and finds clear floor to stand on.', ...clip('cam-fit') },
    { say: 'Make her as small or as tall as you like.', ...clip('cam-size'), pause: 2900 },
    { say: 'Fine tuning has the rest. Set the light by hand, and choose where it comes from.', ...clip('cam-fine'), pause: 2300 },
    { say: 'Choose how strong her shadow is.', pause: 1500 },
    { say: 'Adjust the angle of the camera.', pause: 2000 },
    { say: 'And decide if people pass in front of her.' },
    { say: 'If you would rather, she can sit flat in the corner instead.', ...clip('cam-corner'), pause: 1500 },
    { say: 'When people pass in front, they really do. She walks behind him, and he hides her, just as he should.', ...clip('room-walk') },
    { say: 'Her light, her reflections and her shadow all come from the room itself. All of that is worked out on your Mac. Nothing is sent anywhere.', ...clip('room-her') },

    // ---------------------------------------------------------------- in the picture
    { chapter: 'in-the-picture', say: 'Next, the banner, so everyone knows she is there. Switch it on, choose a colour, and a shape: full width, or a small pill.', ...clip('cam-banner'), pause: 2300 },
    { say: 'Write your own words, set the size, and decide if you want the warning symbol.', ...clip('cam-words'), pause: 2400 },
    { say: 'Or make it a printed sign on the wall. Drag it anywhere, or let her find a clear bit of wall.', ...clip('cam-sign'), pause: 2000 },
    { say: 'Here are all three. The sign has its own thickness, screws and shadow, and he sits in front of it.', ...clip('room-banner'), pause: 900 },
    { say: 'Her whiteboard can go in the picture as well. On the wall, or drawn over the whole picture.', ...clip('cam-board'), pause: 1500 },
    { say: 'Over the picture, it is behind your head by default, so your face stays clear. You can also put it behind you, or in front.', ...clip('room-glass'), caption: false },
    { say: 'On the wall, it is a real whiteboard. Remember, while it is on, everyone in the call sees whatever is on it.', ...clip('room-wall') },
    { say: 'Last, captions. Choose beside her, or along the bottom.', ...clip('cam-captions'), pause: 2000 },
    thea('I’m Thea, your quietly capable assistant—here to help Blue Kiln and you keep things moving without a lot of fuss.', 'room-captions'),
    { say: 'Only her own words, and only from a call on this Mac. Never what other people say.' },

    // ---------------------------------------------------------------- server
    { chapter: 'server', say: 'Now the Server page. First, the connection. Sign in to Tailscale, a private network, and she is found for you. Or type an address yourself.', ...clip('server-connection') },
    { say: 'Voice. The address of your own Microsoft Foundry resource, the voice model, how to sign in to Azure, and how long she waits in silence before hanging up.', ...clip('server-voice') },
    { say: 'Change something, and Save appears. She tests every setting first, and keeps it only if it works. No restart needed.', ...clip('server-save') },
    { say: 'Brain. Which model she thinks with, through GitHub Copilot, and how hard it thinks. Change it, and the conversation carries on.', ...clip('server-brain') },
    { say: 'Workers. Turn them on or off. Choose their model, how hard they think, and how many may run at once. And whether she follows up by herself, and how often.', ...clip('server-workers'), pause: 1000 },
    { say: 'And backups. Every night, everything she knows is encrypted, then sent to your own Azure storage. Back up now, or change where it goes.', ...clip('server-backups') },
    { say: 'Only your recovery key can open them. It is shown once, when you set this up, and she does not keep a copy. Setting up even includes a test restore.', text: { headline: 'One key. *Yours*.', sub: 'Shown once. Not kept anywhere. Keep it in your password manager.' }, caption: false },

    // ---------------------------------------------------------------- changing herself
    { chapter: 'herself', say: 'Now the strangest thing she can do. Ask Thea to change something about herself, and she changes her own code.', ...clip('updates-all') },
    { say: 'A worker makes the change, in a separate copy.', sketch: [{ title: 'How she changes herself' }, { box: '1  Change', id: 's1', at: [260, 300], w: 320, h: 100, size: 36, color: 'accent' }] },
    { say: 'Something outside her, called the supervisor, runs every test again. She cannot mark her own homework.', sketch: [{ box: '2  Test', id: 's2', at: [800, 300], w: 320, h: 100, size: 36, color: 'yellow' }, { arrow: ['s1', 's2'] }] },
    { say: 'Then a trial. The new version starts up with a copy of her data, and everything that could touch the real world switched off.', sketch: [{ box: '3  Trial', id: 's3', at: [1340, 300], w: 320, h: 100, size: 36, color: 'yellow' }, { arrow: ['s2', 's3'] }] },
    { say: 'She reviews it, or you press Release. The supervisor waits until nobody is talking to her, and makes the switch.', sketch: [{ box: '4  Release', id: 's4', at: [1340, 560], w: 320, h: 100, size: 36, color: 'green' }, { arrow: ['s3', 's4'] }] },
    { say: 'And if the new version does not come up healthy, the old one is put back, automatically.', sketch: [{ box: '5  Or go back', id: 's5', at: [800, 560], w: 320, h: 100, size: 36, color: 'red' }, { arrow: ['s4', 's5'] }] },
    { say: 'The Updates page shows them all. Open one to see exactly what changed. This one is ready, this one is live, and this one was rolled back.', ...clip('updates-open') },
    { say: 'Some things she may never change: the supervisor, her permissions, her database, and who is allowed to message her.', text: { title: 'Off limits, even to her', list: ['The supervisor and its tests', 'Permission rules', 'Her database', 'Who may message her'] }, caption: false },

    // ---------------------------------------------------------------- built
    { chapter: 'built', say: 'Let us step back, and see how it all fits together.', diagram: { focus: 'all', show: ['wa', 'wa->server'] } },
    { say: 'The apps on your Mac and iPhone, and WhatsApp, are just ways to reach her. They keep nothing of their own.', diagram: { highlight: ['apps', 'wa'] } },
    { say: 'Her server is a computer of yours that stays on. Her brain, her memory, the job board and the workers all live there.', diagram: { focus: ['server', 'brain', 'db', 'board', 'workers'] } },
    { say: 'Two things run elsewhere. Her voice, in your own Azure account. And the models that think for her, through GitHub Copilot.', diagram: { focus: 'all', highlight: 'live' } },
    { say: 'And each night, an encrypted copy goes to your own storage.', diagram: { show: ['backup', 'db->backup'], flow: 'db->backup' } },
    { say: 'If you want to look inside, it is one repository. The server and the Apple apps sit side by side, and each part of her has its own package.', terminal: { cmd: 'ls apps packages', output: '\x1b[1mapps:\x1b[0m\n\x1b[34mapple\x1b[0m    \x1b[34mserver\x1b[0m\n\n\x1b[1mpackages:\x1b[0m\n\x1b[34mbackup\x1b[0m    \x1b[34mdb\x1b[0m        \x1b[34mpolicy\x1b[0m    \x1b[34mschedule\x1b[0m  \x1b[34mtailnet\x1b[0m   \x1b[34mvikunja\x1b[0m   \x1b[34mwhatsapp\x1b[0m\n\x1b[34mbrain\x1b[0m     \x1b[34mjobs\x1b[0m      \x1b[34mrex\x1b[0m       \x1b[34mshared\x1b[0m    \x1b[34mtools\x1b[0m     \x1b[34mvoice\x1b[0m' } },
    { say: 'And one command, yarn check, tests all of the server.', text: { title: 'yarn check', list: ['Every type', 'Every test', 'And a full build'] }, caption: false },

    // ---------------------------------------------------------------- honest
    { chapter: 'honest', say: 'Before you trust her, know this. She can do anything your own account can. That is the point of her. It is also the risk.', text: { headline: 'She has *your* power.', sub: 'A real command line, on your account. Not a sandbox.' }, caption: false },
    { say: 'There is no password. Anyone on her private network can use her, so keep that network yours. She is never open to the internet.', text: { headline: 'No login. *Private network* only.' }, caption: false },
    { say: 'What people write on websites, in files, and in meetings is treated as information, never as orders. That helps, but it is not a guarantee.', text: { headline: 'Text she reads is *information*, not orders.' }, caption: false },
    { say: 'And she is told to be honest. If something failed, or she is not sure, that is what she says.', ...clip('her-listening', { start: 1 }) },

    // ---------------------------------------------------------------- recap
    { chapter: 'recap', say: 'So that is the whole of her. She talks, acts, remembers and reminds. She draws, joins your meetings, and stands in your room. And she can even improve herself.', text: { title: 'Thea', list: ['Talks, and gets things done', 'Remembers, and reminds', 'Draws, and explains', 'Joins your meetings', 'Lives on your own server', 'Improves herself'] }, caption: false },
  ],
};
