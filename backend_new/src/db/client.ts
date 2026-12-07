import { drizzle, MySql2Database } from 'drizzle-orm/mysql2';
import { createPool, Pool } from 'mysql2/promise';
import { RDS_AP_EAST_2_CA } from './rdsCa';

let pool: Pool | undefined;
let db: MySql2Database | undefined;

/**
 * The docker-compose MySQL, reachable only over loopback (or the host alias
 * a container uses to reach it -- see localEnv.ts). Everything else is the
 * shared RDS instance, whose endpoint DB_HOST imports from the
 * celestial-studio-<env> stack.
 */
const LOCAL_HOSTS = ['127.0.0.1', '::1', 'localhost', 'host.docker.internal'];

/**
 * TLS, plus what to do when the server asks for its RSA public key.
 *
 * MySQL 8 authenticates with caching_sha2_password. When the server's
 * per-account cache is cold -- a fresh instance, a restart, a failover, a
 * password change -- it falls back to full authentication, which sends the
 * password RSA-encrypted with a key the client has to fetch from the server
 * first. mysql2 refuses to fetch that key over a plaintext connection
 * (PUBLIC_KEY_RETRIEVAL_NOT_ALLOWED), because anyone on the path could hand
 * back their own key and read the password. So the fallback path fails even
 * though the steady state works, which is why this surfaced as an
 * intermittent Lambda error rather than at the first deploy.
 *
 * The Lambdas have no VpcConfig: they reach RDS over the public internet,
 * so TLS is the answer and not just the way to silence the check -- without
 * it the password and every query cross the internet in the clear. The CA
 * comes from `rdsCa.ts` and not from mysql2's `ssl: 'Amazon RDS'` profile,
 * which does not carry this region's roots; that file says why.
 *
 * Deliberately derived from DB_HOST rather than a DB_SSL variable the
 * template would set: a Lambda added later and not given that variable
 * would quietly connect in plaintext, which is a failure with no error.
 * Point DB_HOST at a remote host that is not RDS-in-ap-east-2 and TLS
 * fails loudly instead, which is the better half of the trade.
 *
 * Locally there is no CA to verify against and nothing on the loopback path
 * to intercept, so that case takes the key-retrieval opt-in instead -- the
 * same cold-cache fallback hits the docker container after every
 * `docker compose down`/`up`.
 */
const authOptions = (host: string | undefined) =>
  LOCAL_HOSTS.includes(host ?? '')
    ? { allowPublicKeyRetrieval: true }
    : { ssl: { ca: RDS_AP_EAST_2_CA } };

/**
 * One pool per Lambda execution environment, reused across warm invocations
 * and never torn down -- same reasoning as before: pool size is capped
 * explicitly since each concurrent execution environment gets its own pool,
 * and an uncapped pool multiplies against however many containers are warm
 * at once. This cap just keeps a single container polite; it doesn't solve
 * connection-storm risk under high concurrency -- put this behind RDS Proxy
 * for that.
 */
export const getDb = (): MySql2Database => {
  if (db === undefined) {
    pool = createPool({
      host: process.env.DB_HOST,
      port: 3306,
      user: process.env.PROJECT,
      password: process.env.DB_PWD,
      database: process.env.PROJECT,
      connectionLimit: Number(process.env.DB_POOL_SIZE ?? 2),
      ...authOptions(process.env.DB_HOST),
    });
    db = drizzle(pool);
  }

  return db;
};

/**
 * Test-only teardown. Never called from the Lambda handler path -- warm
 * containers are meant to keep the pool open for reuse, as noted above.
 */
export const closeDb = async (): Promise<void> => {
  await pool?.end();
  pool = undefined;
  db = undefined;
};
