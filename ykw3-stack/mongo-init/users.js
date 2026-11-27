// Run by start.sh against the private, auth-less mongod.
// 1. Initiates the single-node replica set (needed for the account server's transactions) if it isn't yet.
// 2. Creates or updates the one user the stack uses: `ykw3`, which can only read and write the `ykw3` database
//    (account server, gate, friends stub).

try {
	rs.status();
} catch (e) {
	if (e.codeName !== 'NotYetInitialized') throw e;
	rs.initiate({ _id: 'rs0', members: [{ _id: 0, host: 'localhost:27017' }] });
	print('mongo-init: replica set initiated');
}
for (let i = 0; i < 120 && !db.hello().isWritablePrimary; i++) sleep(500);
if (!db.hello().isWritablePrimary) throw new Error('replica set did not become primary');

const app = db.getSiblingDB('ykw3');
const roles = [{ role: 'readWrite', db: 'ykw3' }];
const pwd = process.env.MONGO_PASSWORD;

if (app.getUser('ykw3')) {
	app.updateUser('ykw3', { pwd, roles });
	print('mongo-init: updated user ykw3');
} else {
	app.createUser({ user: 'ykw3', pwd, roles });
	print('mongo-init: created user ykw3');
}
