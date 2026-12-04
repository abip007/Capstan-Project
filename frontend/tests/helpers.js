import { vi } from "vitest";

// Replace global fetch with a mock that returns the given responses in order.
export function mockFetch(...responses) {
  const fn = vi.fn();
  for (const { status = 200, body = {} } of responses) {
    fn.mockResolvedValueOnce({
      ok: status >= 200 && status < 300,
      status,
      json: () => Promise.resolve(body),
    });
  }
  vi.stubGlobal("fetch", fn);
  return fn;
}

export const sampleResult = {
  student_id: "STU001",
  student_name: "Alice Rahman",
  subjects: [
    { subject: "Mathematics", marks: "92.00", grade: "A+" },
    { subject: "Physics", marks: "85.00", grade: "A" },
  ],
  total_marks: "177.00",
  average: "88.50",
  source: "database",
};
