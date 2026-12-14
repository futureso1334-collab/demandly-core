// Creates (or promotes) the first admin. Usage: DATABASE_URL=... npm run create-admin -- +919999999999 "Name"
import pg from 'pg';
const [phone, name = 'Admin'] = process.argv.slice(2);
if (!phone || !/^\+[1-9][0-9]{7,14}$/.test(phone) || !process.env.DATABASE_URL) { console.error('usage: DATABASE_URL=... create-admin <+E164 phone> [name]'); process.exit(1); }
const pool = new pg.Pool({ connectionString: process.env.DATABASE_URL, max: 1 });
const r = await pool.query(`INSERT INTO users (phone, name, role) VALUES ($1,$2,'admin') ON CONFLICT (phone) DO NOTHING RETURNING id`, [phone, name]);
console.log(r.rows[0] ? `admin created: ${r.rows[0].id}` : 'a user with this phone already exists; nothing changed');
await pool.end();
