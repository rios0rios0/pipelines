/**
 * Runs one server for as long as the process that started this one lives, and leaves nothing behind.
 *
 *     node serve.mjs <folder> <command> [argument]...
 *
 * The caller holds the other end of this process's stdin. The system closes it whenever the caller ends,
 * also when somebody kills it with a signal no program can answer. The server then ends with every
 * process it started, and the folder goes. Killing the server alone would leave its children running.
 */
import { spawn } from 'node:child_process';
import { rmSync } from 'node:fs';

const [folder, command, ...rest] = process.argv.slice(2);

// A process group of its own, so that one signal reaches all of it.
const server = spawn(command, rest, { cwd: folder, detached: true, stdio: ['ignore', 'inherit', 'inherit'] });

const stop = () => {
  try {
    process.kill(-server.pid, 'SIGKILL');
  } catch {
    // It has already ended.
  }
  // Repeated, because a process that is still ending can write once more.
  rmSync(folder, { recursive: true, force: true, maxRetries: 20, retryDelay: 100 });
  process.exit(1);
};

server.once('error', stop);
server.once('exit', stop);
process.stdin.once('end', stop).once('error', stop).resume();
['SIGINT', 'SIGTERM', 'SIGHUP'].forEach((signal) => process.once(signal, stop));
