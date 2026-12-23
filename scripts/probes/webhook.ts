import { createHmac, timingSafeEqual } from "node:crypto";

export function verifySignature(body: Buffer, signature: string | undefined, secret: string): boolean {
  if (!secret || !signature || !/^[a-fA-F0-9]{64}$/.test(signature)) return false;
  const expected = createHmac("sha256", secret).update(body).digest();
  return timingSafeEqual(expected, Buffer.from(signature, "hex"));
}
