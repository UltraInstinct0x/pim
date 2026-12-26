// Web Push by its standards: a message encrypted for one browser (RFC 8291, `aes128gcm`), and the server's proof of who
// sends it (VAPID, RFC 8292). The push service in between sees that something was sent, never what.

import { createCipheriv, createECDH, createHmac, createPrivateKey, generateKeyPairSync, randomBytes, sign } from "node:crypto";

/** A browser's subscription, as its page got it: base64url texts. */
export type Subscription = { readonly endpoint: string; readonly p256dh: string; readonly auth: string };

/** The server's key pair: `publicKey` (the browser's `applicationServerKey`) and `privateKey` (a JWK's `d`), base64url. */
export type Keys = { readonly publicKey: string; readonly privateKey: string };

export function makeKeys(): Keys {
	const { x, y, d } = generateKeyPairSync("ec", { namedCurve: "P-256" }).privateKey.export({ format: "jwk" });
	const publicKey = Buffer.concat([Buffer.from([4]), Buffer.from(x!, "base64url"), Buffer.from(y!, "base64url")]);
	return { publicKey: publicKey.toString("base64url"), privateKey: d! };
}

/** The `Authorization` header for `endpoint`'s push service, good until `expires` (seconds). */
export function vapid(endpoint: string, { publicKey, privateKey }: Keys, subject: string, expires: number): string {
	const point = Buffer.from(publicKey, "base64url");
	const key = createPrivateKey({
		format: "jwk",
		key: { kty: "EC", crv: "P-256", d: privateKey, x: point.subarray(1, 33).toString("base64url"), y: point.subarray(33).toString("base64url") },
	});
	const part = (value: unknown) => Buffer.from(JSON.stringify(value)).toString("base64url");
	const claims = `${part({ typ: "JWT", alg: "ES256" })}.${part({ aud: new URL(endpoint).origin, exp: expires, sub: subject })}`;
	const proof = sign("sha256", Buffer.from(claims), { key, dsaEncoding: "ieee-p1363" }).toString("base64url");
	return `vapid t=${claims}.${proof}, k=${publicKey}`;
}

/** `text` for the browser of `subscription` alone: the request's body. */
export function seal(text: string, { p256dh, auth }: Subscription): Buffer {
	const theirs = Buffer.from(p256dh, "base64url");
	const ours = createECDH("prime256v1");
	const own = ours.generateKeys();
	const salt = randomBytes(16);
	const shared = hkdf(Buffer.from(auth, "base64url"), ours.computeSecret(theirs), Buffer.concat([Buffer.from("WebPush: info\0"), theirs, own]), 32);
	const key = hkdf(salt, shared, Buffer.from("Content-Encoding: aes128gcm\0"), 16);
	const nonce = hkdf(salt, shared, Buffer.from("Content-Encoding: nonce\0"), 12);
	const cipher = createCipheriv("aes-128-gcm", key, nonce);
	// One record, its last: the text, then 2.
	const body = Buffer.concat([cipher.update(text), cipher.update(Buffer.from([2])), cipher.final(), cipher.getAuthTag()]);
	const size = Buffer.alloc(4);
	size.writeUInt32BE(4096);
	return Buffer.concat([salt, size, Buffer.from([own.length]), own, body]);
}

function hkdf(salt: Buffer, secret: Buffer, info: Buffer, length: number): Buffer {
	const key = createHmac("sha256", salt).update(secret).digest();
	return createHmac("sha256", key).update(info).update(Buffer.from([1])).digest().subarray(0, length);
}
