import { describe, expect, it, vi } from "vitest";
import { getResult, login, uploadResults } from "../src/api.js";
import { mockFetch, sampleResult } from "./helpers.js";

describe("api", () => {
  it("getResult calls the lookup endpoint with an encoded id", async () => {
    const fetch = mockFetch({ body: sampleResult });
    await expect(getResult("STU 1")).resolves.toEqual(sampleResult);
    expect(fetch).toHaveBeenCalledWith("/api/results/STU%201/");
  });

  it("login posts JSON credentials", async () => {
    const fetch = mockFetch({ body: { token: "abc" } });
    await expect(login("teacher", "pw")).resolves.toEqual({ token: "abc" });
    const [url, opts] = fetch.mock.calls[0];
    expect(url).toBe("/api/auth/login/");
    expect(opts.method).toBe("POST");
    expect(JSON.parse(opts.body)).toEqual({ username: "teacher", password: "pw" });
  });

  it("uploadResults sends the token and a multipart form", async () => {
    const fetch = mockFetch({ status: 201, body: { created: 1 } });
    const file = new File(["a,b"], "r.csv", { type: "text/csv" });
    await uploadResults("tok", file);
    const [url, opts] = fetch.mock.calls[0];
    expect(url).toBe("/api/results/upload/");
    expect(opts.headers.Authorization).toBe("Token tok");
    expect(opts.body.get("file")).toBeInstanceOf(File);
  });

  it("uses the server's detail message for errors", async () => {
    mockFetch({ status: 404, body: { detail: "Not here" } });
    await expect(getResult("X")).rejects.toMatchObject({ message: "Not here", status: 404 });
  });

  it("falls back to non_field_errors, then a generic message", async () => {
    mockFetch(
      { status: 400, body: { non_field_errors: ["Bad login"] } },
      { status: 500, body: {} }
    );
    await expect(login("a", "b")).rejects.toThrow("Bad login");
    await expect(getResult("X")).rejects.toThrow("Request failed (500)");
  });

  it("copes with a response body that is not JSON", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn().mockResolvedValue({ ok: false, status: 502, json: () => Promise.reject() })
    );
    await expect(getResult("X")).rejects.toThrow("Request failed (502)");
  });
});
