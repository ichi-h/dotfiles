import { closeSync, constants, openSync, writeSync } from 'node:fs';

// Loaded only by pi-attempt. Send small, selected events on the inherited
// pipe; Pi's own stdout and stderr never reach the collector.
export default function (pi) {
    const inheritedFd = Number(process.env.PI_ATTEMPT_EVENT_FD);
    if (!Number.isInteger(inheritedFd) || inheritedFd < 3) return;
    delete process.env.PI_ATTEMPT_EVENT_FD;
    // Node opens the replacement close-on-exec. A tool or detached child
    // must not inherit the writer or keep the Python reader waiting for EOF.
    const fd = openSync(`/proc/self/fd/${inheritedFd}`, constants.O_WRONLY);
    closeSync(inheritedFd);

    function send(event) {
        const data = Buffer.from(JSON.stringify(event) + '\n');
        for (let offset = 0; offset < data.length;) {
            offset += writeSync(fd, data, offset, data.length - offset);
        }
    }

    let answer = [];
    for (const type of ['agent_start', 'agent_end', 'turn_start', 'turn_end']) {
        pi.on(type, () => send({ type }));
    }
    pi.on('tool_execution_start', ({ type, toolName }) => send({ type, toolName }));
    pi.on('tool_execution_end', ({ type, toolName, isError, durationMs }) => {
        send({ type, toolName, isError, durationMs });
    });
    pi.on('message_end', ({ type, message }) => {
        if (message.role !== 'assistant') return;
        const { stopReason, content, usage } = message;
        const { input, output, cacheRead, cacheWrite } = usage ?? {};
        send({ type, message: { role: 'assistant', stopReason, usage: { input, output, cacheRead, cacheWrite } } });
        answer = (stopReason === 'stop' || stopReason === 'length') && Array.isArray(content)
            ? content.filter((block) => block.type === 'text' && typeof block.text === 'string')
            : [];
    });
    pi.on('session_shutdown', ({ reason }) => {
        if (reason !== 'quit') return;
        let text = '';
        let chars = 0;
        let chunk_index = 0;
        for (const block of answer) {
            for (const char of block.text) {
                if (chars === 1024) {
                    send({ type: 'answer_text', text, chunk_index: chunk_index++, chunk_end: false });
                    text = '';
                    chars = 0;
                }
                text += char;
                chars++;
            }
        }
        if (chars) send({ type: 'answer_text', text, chunk_index, chunk_end: true });
    });
}
