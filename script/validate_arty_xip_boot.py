"""Validate autonomous QSPI XIP FreeRTOS boot (no UART image upload) on Arty A7-35T."""
import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import re
import sys
from time import monotonic

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'build/deps/pyserial'))

CHECKS = b'CHECK preemption=1 registers=1 critical=1 queue=1 notify=1\r\n'
RESULT = re.compile(rb'FREERTOS PASS tick=(\d+) switches=(\d+) queue=(\d+) msip=(\d+) plic=(\d+) uart=(\d+)\r\n')
ALIVE = re.compile(rb'RTOS ALIVE tick=(\d+) queue=(\d+)\r\n')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--port', default='COM5')
    parser.add_argument('--boot-timeout', type=float, default=90.0)
    parser.add_argument('--expect-slot', required=True, help='e.g. "SLOT A 0x30e00010"')
    parser.add_argument('--alive-samples', type=int, default=5)
    parser.add_argument('--output-dir', type=Path, required=True)
    args = parser.parse_args()

    import serial
    out = args.output_dir.resolve()
    out.mkdir(parents=True, exist_ok=True)
    report = {
        'mode': 'hardware_xip',
        'status': 'running',
        'port': args.port,
        'expected_slot': args.expect_slot,
        'started_utc': datetime.now(timezone.utc).isoformat(),
    }
    captured = bytearray()
    try:
        port = serial.Serial(port=None, baudrate=115200, timeout=1.0, write_timeout=3)
        port.dtr = False
        port.rts = False
        port.port = args.port
        port.open()
        with port:
            port.reset_input_buffer()
            print(f'Listening for autonomous XIP boot ({args.expect_slot})...', flush=True)
            deadline = monotonic() + args.boot_timeout
            while monotonic() < deadline:
                line = port.readline()
                if line:
                    captured.extend(line)
                    print('RX:', line.decode('ascii', errors='replace').rstrip(), flush=True)
                    if b'FREERTOS PASS' in line:
                        break
                    if b'BOOT UART 64K' in line:
                        raise RuntimeError('Fell back to BOOT UART 64K instead of booting XIP Flash!')
                    if b'FREERTOS FAIL' in line:
                        raise RuntimeError('FreeRTOS self-test reported FREERTOS FAIL')
            else:
                raise RuntimeError('Timed out waiting for FREERTOS PASS from XIP Flash')

            raw = bytes(captured)
            if b'BOOT FLASH\r\n' not in raw:
                raise RuntimeError('Missing BOOT FLASH banner')
            if (args.expect_slot + '\r\n').encode('ascii') not in raw:
                raise RuntimeError(f'Missing expected slot tag {args.expect_slot!r}')
            if CHECKS not in raw:
                raise RuntimeError('Missing FreeRTOS CHECK line')
            m = RESULT.search(raw)
            if not m:
                raise RuntimeError('Missing complete FREERTOS PASS counters')
            tick, switches, queue, msip, plic, uart = map(int, m.groups())
            if tick < 60 or switches < 20 or queue < 10 or msip != 1 or plic != 1:
                raise RuntimeError(f'Counters below threshold: {m.groups()}')
            report['counters'] = dict(tick=tick, switches=switches, queue=queue,
                                      msip=msip, plic=plic, uart=uart)

            port.write(b'R')
            uart_ok = False
            alive = []
            start = monotonic()
            deadline = start + max(30.0, args.alive_samples * 3.0)
            while len(alive) < args.alive_samples and monotonic() < deadline:
                line = port.readline()
                if not line:
                    continue
                captured.extend(line)
                print('RX:', line.decode('ascii', errors='replace').rstrip(), flush=True)
                if b'UART IRQ PASS count=1' in line:
                    uart_ok = True
                am = ALIVE.search(line)
                if am:
                    atick, aqueue = map(int, am.groups())
                    if alive and (atick <= alive[-1]['tick'] or aqueue <= alive[-1]['queue']):
                        raise RuntimeError('Non-monotonic RTOS ALIVE counters')
                    alive.append(dict(tick=atick, queue=aqueue,
                                      elapsed_seconds=monotonic() - start))
            if not uart_ok:
                raise RuntimeError('Missing UART IRQ PASS count=1')
            if len(alive) != args.alive_samples:
                raise RuntimeError(f'Only got {len(alive)}/{args.alive_samples} ALIVE samples')
            report['uart_interrupt_task_passed'] = True
            report['alive_samples'] = alive
            report['status'] = 'passed'
    except Exception as exc:
        report['status'] = 'failed'
        report['error'] = str(exc)
        raise
    finally:
        report['ended_utc'] = datetime.now(timezone.utc).isoformat()
        (out / 'xip_validation.log').write_bytes(bytes(captured))
        (out / 'xip_validation.json').write_text(json.dumps(report, indent=2), encoding='utf-8')
    print(f'XIP BOOT PASS ({args.expect_slot})', flush=True)


if __name__ == '__main__':
    main()
