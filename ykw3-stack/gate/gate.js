// gate: the front door for consoles and Clockwork. Nothing here talks to any other network.
//
//   POST /net/ac
//     Real consoles (Nimbus friend account 3, the "dev" NASC environment): every login, friends and games, goes to
//     the local account server. It checks the console's certificate and creates the account on the first friends
//     login, with the password the console makes up.
//
//   /v1/api/... (any method)
//     The console's account (act) module: friend account 3's act account logs in here. Relayed unchanged to the
//     local account server. The eShop's service tokens come from here too (seedServices).
//
//   POST /clockwork/register (form field `key` = CLOCKWORK_KEY, in the body only; public, built into Clockwork)
//     For Clockwork (a PC port of the 3DS games, no real console certificate). It mints a fresh PID in
//     [1800000000, 1999999999], a NEX password and a secret, and stores the account with clockwork: true.
//     Off while CLOCKWORK_KEY is empty.
//
//   POST /ac
//     Clockwork logins only: the secret in the `clockwork` field instead of a console certificate.
//
// Based on the idea of Protarium-Network/nasc-router (AGPL-3.0), rewritten.
'use strict';
const http = require('node:http');
const crypto = require('node:crypto');
const { MongoClient } = require('mongodb');

const PORT = Number(process.env.GATE_PORT || 7070);
const LOCAL = process.env.GATE_LOCAL_URL || 'http://account:7071';
const LOCAL_HOST = process.env.GATE_LOCAL_HOST || 'nasc.ykw3.internal'; // account server's PN_ACT_CONFIG_DOMAINS_NASC
const ACCOUNT_HOST = process.env.GATE_ACCOUNT_HOST || 'account.ykw3.lan'; // account server's PN_ACT_CONFIG_DOMAINS_NNAS
// Ships inside Clockwork, so it's public. It only lets people make new Clockwork accounts (capped per IP and per day).
const CLOCKWORK_KEY = process.env.GATE_CLOCKWORK_KEY || '';
if (CLOCKWORK_KEY && CLOCKWORK_KEY.length < 16) throw new Error('GATE_CLOCKWORK_KEY must be 16+ chars (or empty: no new Clockwork accounts)');
const CLOCKWORK_DAILY = Number(process.env.GATE_CLOCKWORK_DAILY || 200); // new Clockwork accounts per day, everyone together

const b64d = (s) => Buffer.from(String(s).replace(/\*/g, '=').replace(/\./g, '+').replace(/-/g, '/'), 'base64').toString();
const b64e = (s) => Buffer.from(s).toString('base64').replace(/\+/g, '.').replace(/\//g, '-').replace(/=/g, '*');
const log = (...a) => console.log(new Date().toISOString(), ...a);

const mongo = new MongoClient(process.env.MONGO_URI);
const db = () => mongo.db();

// Creates/updates one entry per game in the account server's `servers` collection from env, so the account
// server knows where to send consoles and which game server ID / title IDs belong to it.
//
// GATE_GAMES lists env prefixes as PREFIX=Service name, separated by ";". Each game reads
// <PREFIX>_GAME_SERVER_ID, <PREFIX>_TITLE_IDS, <PREFIX>_AUTH_PORT and <PREFIX>_SERVER_AES_KEY.
// A game with no game server ID or title IDs is switched off: its entry is removed.
async function seed() {
	const games = (process.env.GATE_GAMES || 'YKW3=Yo-kai Watch 3').split(';').map((g) => g.trim()).filter(Boolean);
	for (const game of games) {
		const [prefix, name] = game.split('=').map((x) => x.trim());
		const env = (key) => (process.env[`${prefix}_${key}`] || '').trim();
		const titleIDs = env('TITLE_IDS').split(',').map((t) => t.trim().toUpperCase()).filter(Boolean);
		const gameServerID = env('GAME_SERVER_ID').toUpperCase();
		const servers = db().collection('servers');

		if (!gameServerID || !titleIDs.length) {
			const { deletedCount } = await servers.deleteOne({ service_name: name });
			log(`${name}: off (no game server ID or title IDs)${deletedCount ? ', removed its server entry' : ''}`);
			continue;
		}

		const doc = {
			service_name: name,
			service_type: 'nex',
			game_server_id: gameServerID,
			title_ids: titleIDs,
			access_mode: 'prod',
			maintenance_mode: false,
			device: 2,
			ip: process.env.PUBLIC_IP,
			port: Number(env('AUTH_PORT')),
			aes_key: env('SERVER_AES_KEY')
		};
		if (!doc.port || !/^[0-9a-f]{64}$/i.test(doc.aes_key)) throw new Error(`${prefix}_AUTH_PORT and ${prefix}_SERVER_AES_KEY (64 hex chars) must be set`);
		await servers.updateOne({ service_name: name }, { $set: doc }, { upsert: true });
		log(`${name}: ${doc.ip}:${doc.port}, game server ID ${gameServerID}, ${titleIDs.length} title IDs`);
	}
}

// Services that only need a service token from the account server (no NEX game server): the eShop and its push
// notifications. The tokens go only to the homebrew eShop server on the player's own network, which doesn't check
// them, so the key only has to exist. ESHOP_SERVER_AES_KEY unset: the eShop entries are removed.
const ESHOP_SERVICES = [
	['Nintendo eShop', '71a6f5d6430ea0183e3917787d717c46'],
	['Nintendo eShop notifications', '24755a2fe31f4d32ab9aa24ce5a2bdac']
];
async function seedServices() {
	const servers = db().collection('servers');
	const key = (process.env.ESHOP_SERVER_AES_KEY || '').trim();
	for (const [name, clientID] of ESHOP_SERVICES) {
		if (!/^[0-9a-f]{64}$/i.test(key)) {
			const { deletedCount } = await servers.deleteOne({ service_name: name });
			log(`${name}: off (no ESHOP_SERVER_AES_KEY)${deletedCount ? ', removed its server entry' : ''}`);
			continue;
		}
		await servers.updateOne({ service_name: name }, { $set: {
			service_name: name, service_type: 'service', client_id: clientID, title_ids: [],
			access_mode: 'prod', maintenance_mode: false, device: 2, aes_key: key
		} }, { upsert: true });
		log(`${name}: service tokens for client ${clientID}`);
	}
}

let ours = new Set();
async function refresh() {
	try {
		const docs = await db().collection('servers').find({}, { projection: { title_ids: 1 } }).toArray();
		ours = new Set(docs.flatMap((d) => d.title_ids || []).map((t) => t.toUpperCase()));
	} catch (e) { log('refresh failed', e.message); }
}

function nascDateTime() {
	const now = new Date();
	const p = (n) => String(n).padStart(2, '0');
	return `${now.getUTCFullYear()}${p(now.getUTCMonth() + 1)}${p(now.getUTCDate())}${p(now.getUTCHours())}${p(now.getUTCMinutes())}${p(now.getUTCSeconds())}`;
}

function nascError(code) {
	return `retry=${b64e('1')}&returncd=${code === 'null' ? 'null' : b64e(code)}&datetime=${b64e(nascDateTime())}`;
}

const sha256hex = (s) => crypto.createHash('sha256').update(s).digest('hex');

// Same friend code derivation as the Pretendo account server (middleware/nasc.ts)
function friendCode(pid) {
	const buf = Buffer.alloc(4);
	buf.writeUInt32LE(pid);
	const checksum = crypto.createHash('sha1').update(buf).digest()[0] >> 1;
	return parseInt(checksum.toString(16) + pid.toString(16), 16).toString().padStart(12, '0').match(/.{1,4}/g).join('-');
}

// node's fetch won't send a custom Host header, and the account server picks its router by Host
function relay(target, host, headers, body, method = 'POST') {
	return new Promise((resolve, reject) => {
		const req = http.request(new URL(target), { method, headers: { ...headers, host, 'content-length': body.length }, timeout: 15000 }, (res) => {
			const chunks = [];
			res.on('data', (c) => chunks.push(c));
			res.on('end', () => resolve({ status: res.statusCode, type: res.headers['content-type'] || 'text/plain', headers: res.headers, data: Buffer.concat(chunks) }));
		});
		req.on('timeout', () => req.destroy(new Error('upstream timed out')));
		req.on('error', reject);
		req.end(body);
	});
}

const hits = new Map(); // ip -> [count, windowStart]
function limited(ip, max) {
	const now = Date.now();
	const h = hits.get(ip);
	if (!h || now - h[1] > 3600000) { hits.set(ip, [1, now]); return false; }
	return ++h[0] > max;
}

function sameString(a, b) {
	const x = Buffer.from(String(a)), y = Buffer.from(String(b));
	return x.length === y.length && crypto.timingSafeEqual(x, y);
}

// Clockwork: a PC port of the 3DS games, with no real console certificate, so it can't log in like a console. It
// registers here with a secret, then logs in through /ac with clockwork=secret.
// Failed Clockwork logins per IP. A secret is 256 random bits, so guessing is hopeless anyway; this
// keeps anyone from hammering the database trying.
const loginFailures = new Map(); // ip -> [count, windowStart]
function loginBlocked(ip) {
	const h = loginFailures.get(ip);
	return !!h && Date.now() - h[1] < 3600000 && h[0] >= 30;
}
function loginFailed(ip) {
	const now = Date.now();
	const h = loginFailures.get(ip);
	if (!h || now - h[1] > 3600000) loginFailures.set(ip, [1, now]);
	else h[0]++;
}
// both tables forget windows that have ended, so they can't grow without bound
setInterval(() => {
	const now = Date.now();
	for (const table of [hits, loginFailures]) for (const [ip, h] of table) if (now - h[1] > 3600000) table.delete(ip);
}, 600000).unref();

const CLOCKWORK_PIDS = [1800000000, 1999999999];

async function clockworkRegister(params, ip) {
	if (limited(ip, 20)) return [429, { error: 'too many requests' }];
	// the key comes in the POST body only, so it never lands in an access log
	if (!CLOCKWORK_KEY || !sameString(params.get('key') || '', CLOCKWORK_KEY)) return [403, { error: 'bad key' }];

	const accounts = db().collection('nexaccounts');
	// with a public key, this is what stops a flood of accounts: counted in the database, so restarts don't reset it
	const today = await accounts.countDocuments({ clockwork: true, created: { $gt: new Date(Date.now() - 86400000) } });
	if (today >= CLOCKWORK_DAILY) {
		log('CLOCKWORK REGISTER refused: daily limit of', CLOCKWORK_DAILY, 'reached, from', ip);
		return [429, { error: 'too many new accounts today; try again tomorrow' }];
	}
	for (let i = 0; i < 10; i++) {
		const pid = CLOCKWORK_PIDS[0] + crypto.randomInt(CLOCKWORK_PIDS[1] - CLOCKWORK_PIDS[0] + 1);
		const exists = await accounts.findOne({ pid }, { projection: { _id: 1 } });
		if (exists) continue;
		const password = Array.from({ length: 16 }, () => 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789'[crypto.randomInt(62)]).join('');
		const secret = crypto.randomBytes(32).toString('hex');
		await accounts.insertOne({
			pid, password, device_type: '3ds', access_level: 0, server_access_level: 'prod',
			friend_code: friendCode(pid), gate_verified: false, clockwork: true,
			clockwork_secret_hash: sha256hex(secret), created: new Date(), __v: 0
		});
		log('CLOCKWORK REGISTER pid', pid, 'from', ip);
		return [200, { pid, password, secret, friend_code: friendCode(pid) }];
	}
	return [500, { error: 'could not allocate a pid' }];
}

// POST /net/ac: real consoles (friend account 3, "dev" NASC environment, see Nimbus). Everything is answered by the
// local account server.
async function handleNetAC(params, body, headers) {
	let titleID = '', action = '', pid = '';
	try {
		titleID = b64d(params.get('titleid') || '').toUpperCase();
		action = b64d(params.get('action') || '');
		pid = params.has('userid') ? b64d(params.get('userid')) : 'new';
	} catch {}
	log(titleID, 'NET', action, `pid=${pid}`);
	return relay(LOCAL + '/ac', LOCAL_HOST, headers, body);
}

// POST /ac: Clockwork logins. Real consoles use /net/ac and are told nothing here.
async function handleAC(params, ip) {
	let titleID = '', gameID = '', action = '';
	try {
		titleID = b64d(params.get('titleid') || '').toUpperCase();
		gameID = b64d(params.get('gameid') || '');
		action = b64d(params.get('action') || '');
	} catch {}
	if (!params.has('clockwork')) return { status: 200, type: 'text/plain', data: Buffer.from(nascError('null')) };

	if (loginBlocked(ip)) return { status: 200, type: 'text/plain', data: Buffer.from(nascError('122')) };
	const pid = Number(b64d(params.get('userid') || ''));
	const secret = b64d(params.get('clockwork'));
	const wellFormed = Number.isInteger(pid) && pid >= CLOCKWORK_PIDS[0] && pid <= CLOCKWORK_PIDS[1] && /^[0-9a-f]{64}$/.test(secret);
	const account = wellFormed ? await db().collection('nexaccounts').findOne({ pid, clockwork: true }) : null;
	if (!account || !account.clockwork_secret_hash || !sameString(sha256hex(secret), account.clockwork_secret_hash)) {
		loginFailed(ip);
		log(`CLOCKWORK login refused for pid ${wellFormed ? pid : '(malformed)'} from ${ip}`);
		return { status: 200, type: 'text/plain', data: Buffer.from(nascError('102')) };
	}
	if (!ours.has(titleID)) return { status: 200, type: 'text/plain', data: Buffer.from(nascError('110')) };
	if (action !== 'LOGIN') return { status: 200, type: 'text/plain', data: Buffer.from(nascError('null')) };

	const server = await db().collection('servers').findOne({ title_ids: titleID });
	if (!server) return { status: 200, type: 'text/plain', data: Buffer.from(nascError('110')) };
	if (gameID !== server.game_server_id) return { status: 200, type: 'text/plain', data: Buffer.from(nascError('152')) };

	// NEX token, issued exactly like the Pretendo account server does (vendor/account/src/models/nex-token.ts).
	// Field names/types from that schema: info.system_type: SystemType.CTR = 2, info.token_type: TokenType.NEX = 3,
	// info.title_id: mongodb.Long (BigInt), token stored as sha256 hex.
	const token = b64e(crypto.randomBytes(112));
	await db().collection('nextokens').insertOne({
		token: sha256hex(token),
		game_server_id: server.game_server_id,
		pid,
		info: { system_type: 2, token_type: 3, title_id: require('mongodb').Long.fromString(titleID, 16), issued: new Date(), expires: new Date(Date.now() + 3600 * 1000) },
		__v: 0
	});
	const out = new URLSearchParams({
		locator: b64e(`${server.ip}:${server.port}`),
		retry: b64e('0'),
		returncd: b64e('001'),
		token,
		datetime: b64e(nascDateTime())
	});
	log(titleID, 'CLOCKWORK', action, `pid=${pid}`);
	return { status: 200, type: 'text/plain', data: Buffer.from(out.toString()) };
}

http.createServer((req, res) => {
	const chunks = [];
	let size = 0;
	req.on('data', (c) => { size += c.length; if (size > 65536) req.destroy(); else chunks.push(c); });
	req.on('end', async () => {
		const body = Buffer.concat(chunks);
		const ip = req.headers['x-real-ip'] || req.socket.remoteAddress;
		const url = new URL(req.url, 'http://x');
		let params = new URLSearchParams();
		try { params = new URLSearchParams(body.toString()); } catch {}

		try {
			if (req.method === 'POST' && url.pathname === '/clockwork/register') {
				const [status, out] = await clockworkRegister(params, ip);
				res.writeHead(status, { 'content-type': 'application/json' }).end(JSON.stringify(out));
				return;
			}
			if (req.method === 'POST' && url.pathname.replace(/\/$/, '') === '/ac') {
				const r = await handleAC(params, ip);
				res.writeHead(r.status, { 'content-type': r.type }).end(r.data);
				return;
			}
			if (req.method === 'POST' && url.pathname.replace(/\/$/, '') === '/net/ac') {
				const headers = {};
				for (const [k, v] of Object.entries(req.headers)) {
					if (!['host', 'connection', 'content-length', 'x-real-ip', 'x-forwarded-for', 'x-forwarded-proto'].includes(k)) headers[k] = v;
				}
				const r = await handleNetAC(params, body, headers);
				res.writeHead(r.status, { 'content-type': r.type }).end(r.data);
				return;
			}
			if (url.pathname.startsWith('/v1/api/')) {
				// act traffic carries the console's login (password hash, tokens): never logged beyond method and path
				const headers = {};
				for (const [k, v] of Object.entries(req.headers)) {
					if (!['host', 'connection', 'content-length', 'x-real-ip', 'x-forwarded-for', 'x-forwarded-proto'].includes(k)) headers[k] = v;
				}
				const r = await relay(LOCAL + req.url, ACCOUNT_HOST, headers, body, req.method);
				const out = {};
				for (const [k, v] of Object.entries(r.headers)) {
					if (!['connection', 'keep-alive', 'transfer-encoding', 'content-length'].includes(k)) out[k] = v;
				}
				log(`act ${req.method} ${url.pathname} -> ${r.status}`);
				res.writeHead(r.status, out).end(r.data);
				return;
			}
			res.writeHead(404).end();
		} catch (e) {
			log('error', e.message);
			res.writeHead(502).end();
		}
	});
}).listen(PORT, async () => {
	await mongo.connect();
	await seed();
	await seedServices();
	await refresh();
	setInterval(refresh, 60000);
	log(`gate up on ${PORT}, local titles: ${[...ours].join(', ') || 'none'}`);
});
