import { FirebaseOAuthService } from "../src/auth/firebase-oauth.service";

const verifyIdToken = jest.fn();
jest.mock("firebase-admin/auth", () => ({ getAuth: () => ({ verifyIdToken }) }));
jest.mock("firebase-admin/app", () => ({ getApps: () => [{}], cert: jest.fn(), initializeApp: jest.fn() }));

const verify = () =>
  new FirebaseOAuthService({ get: () => "x" } as never).verifyCustomerToken("GOOGLE", "x".repeat(40));
const failWith = (code: string, message = "") =>
  verifyIdToken.mockRejectedValue(Object.assign(new Error(message), { code }));

describe("Firebase token check", () => {
  it.each([
    "auth/argument-error",
    "auth/id-token-expired",
    "auth/id-token-revoked",
    "auth/user-disabled",
    "auth/user-not-found",
  ])("a refused token (%s) is 401", async (code) => {
    failWith(code, "Decoding Firebase ID token failed.");
    await expect(verify()).rejects.toMatchObject({ status: 401 });
  });

  it.each([
    ["auth/argument-error", "Error fetching public keys for Google certs: timeout"],
    ["app/network-error", "down"],
    ["app/invalid-credential", "bad key"],
    ["auth/internal-error", "?"],
  ])("a token that could not be checked (%s, %s) is 503", async (code, message) => {
    failWith(code, message);
    await expect(verify()).rejects.toMatchObject({ status: 503 });
  });

  it("a valid token works; another provider's token is 401", async () => {
    verifyIdToken.mockResolvedValue({ uid: "u", email: "a@b.c", firebase: { sign_in_provider: "google.com" } });
    await expect(verify()).resolves.toMatchObject({ subject: "u", email: "a@b.c" });
    verifyIdToken.mockResolvedValue({ uid: "u", firebase: { sign_in_provider: "password" } });
    await expect(verify()).rejects.toMatchObject({ status: 401 });
  });
});
