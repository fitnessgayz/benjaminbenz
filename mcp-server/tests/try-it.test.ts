import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { InMemoryTransport } from "@modelcontextprotocol/sdk/inMemory.js";
import { expect, it } from "vitest";

import { GruntrWorkouts } from "../src/gruntr-workouts.js";
import { createMemberMcpServer } from "../src/member-mcp-server.js";
import { sample, sampleClient } from "../try-it/sample-client.js";

it("answers every member tool from made-up data", async () => {
  const data = sampleClient();
  const [here, there] = InMemoryTransport.createLinkedPair();
  await createMemberMcpServer(data, sample.email, new GruntrWorkouts(data, sample.email, sample.id), sample.id).connect(there);
  const client = new Client({ name: "test", version: "1" });
  await client.connect(here);
  const call = async (name: string, args = {}) => {
    const result = await client.callTool({ name, arguments: args });
    expect(result.isError).toBeFalsy();
    return result.structuredContent as Record<string, any>;
  };
  // Both stores turn down tools that leave any of these out.
  for (const tool of (await client.listTools()).tools) {
    expect(tool.annotations).toMatchObject({ title: expect.any(String), readOnlyHint: true, destructiveHint: false, openWorldHint: false });
    expect(tool.name.length).toBeLessThanOrEqual(64);
  }
  expect((await call("get_gruntr_account")).display_name).toBe("Sample Member");
  expect((await call("get_workouts", { days: 7 })).workout_count).toBe(3);
  const bench = await call("get_exercise_history", { exercise: "bench press", days: 120 });
  expect(bench.exercise).toBe("Barbell Bench Press");
  expect(bench.sets[0].weight_lb).toBeGreaterThan(bench.sets.at(-1).weight_lb);
  expect((await call("get_current_program")).program.workouts).toHaveLength(3);
  expect((await call("get_saved_routines")).routines).toHaveLength(1);
});
