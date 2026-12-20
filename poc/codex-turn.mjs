import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const [path, sessionId, requestHeader] = process.argv.slice(2);
assert.ok(path && sessionId && requestHeader, 'Usage: node codex-turn.mjs <rollout.jsonl> <session-id> <request-header>');

const lines = readFileSync(path, 'utf8').split(/\r?\n/);
const tail = lines.pop();
const records = lines.filter(Boolean).map((line) => JSON.parse(line));
if (tail?.trim()) {
  try {
    records.push(JSON.parse(tail));
  } catch {
    // A writer may still be appending the last line. An incomplete turn is rejected below.
  }
}
assert.equal(records[0]?.type, 'session_meta');
assert.equal(records[0]?.payload.id, sessionId);

function textOf(message, kind) {
  return message.content.filter((part) => part.type === kind).map((part) => part.text).join('');
}

const turns = [];
let turn;
for (const { type, payload } of records) {
  if (type === 'event_msg' && payload.type === 'task_started') {
    turn = { id: payload.turn_id, input: [], final: [] };
    turns.push(turn);
  } else if (turn && type === 'response_item' && payload.type === 'message') {
    if (payload.role === 'user') turn.input.push(textOf(payload, 'input_text'));
    if (payload.role === 'assistant' && payload.phase === 'final_answer') {
      turn.final.push(textOf(payload, 'output_text'));
    }
  } else if (turn && type === 'event_msg' && payload.type === 'task_complete' && payload.turn_id === turn.id) {
    turn.complete = payload;
    turn = undefined;
  }
}

const matches = turns.filter(({ input }) => input.some((body) => body.split(/\r?\n/, 1)[0] === requestHeader));
assert.equal(matches.length, 1, 'Request must match exactly one user turn');
const [matched] = matches;
assert.ok(matched.complete, 'The matching turn has no completion record');
assert.equal(matched.final.length, 1, 'The matching turn must have exactly one final assistant answer');
const [answer] = matched.final;
assert.ok(answer, 'Empty assistant answer');
assert.equal(answer, matched.complete.last_agent_message, 'Final answer disagrees with turn completion');
console.log(JSON.stringify({ sessionId, turnId: matched.id, requestHeader, answer }));
