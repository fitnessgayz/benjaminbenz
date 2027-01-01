import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";

import { GruntrWorkouts } from "../src/gruntr-workouts.js";
import { createMemberMcpServer } from "../src/member-mcp-server.js";
import { sample, sampleClient } from "./sample-client.js";

// The real member tools, over made-up data, on this computer only.
const client = sampleClient();
await createMemberMcpServer(client, sample.email, new GruntrWorkouts(client, sample.email, sample.id), sample.id)
  .connect(new StdioServerTransport());
