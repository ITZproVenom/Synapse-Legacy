"""Capture only the isolated DEBUG opening fixture on a booted simulator."""
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time


def finish(recorder):
    if recorder.poll() is None:
        recorder.send_signal(signal.SIGINT)
    try:
        recorder.wait(timeout=15)
    except subprocess.TimeoutExpired:
        recorder.kill()
        recorder.wait(timeout=5)
        raise RuntimeError("Simulator recorder did not finalize after SIGINT")


def main():
    device, bundle, filename = sys.argv[1:]
    capture = Path(filename)
    simctl = ["xcrun", "simctl"]
    with tempfile.TemporaryDirectory() as tmp:
        log = Path(tmp) / "simctl-record.log"
        with log.open("wb") as sink:
            recorder = subprocess.Popen(
                [*simctl, "io", device, "recordVideo", "--codec=h264", str(capture)],
                stdout=sink, stderr=subprocess.STDOUT, start_new_session=True,
            )
            try:
                deadline = time.monotonic() + 90
                while b"Recording started" not in log.read_bytes():
                    if recorder.poll() is not None or time.monotonic() >= deadline:
                        raise RuntimeError("Simulator recorder never reported readiness")
                    time.sleep(0.2)
                print("Simulator recorder is ready; launching the offline opening", flush=True)
                subprocess.run(
                    [*simctl, "launch", device, bundle,
                     "-synapse-onboarding-ui-fixture", "--synapse-record-opening"],
                    check=True, timeout=50,
                )
                time.sleep(6)
            finally:
                try:
                    finish(recorder)
                finally:
                    print(log.read_text(errors="replace"), flush=True)
                    subprocess.run(
                        [*simctl, "terminate", device, bundle],
                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=15,
                    )
    if not capture.is_file() or capture.stat().st_size == 0:
        raise RuntimeError("Simulator did not produce a recording")


if __name__ == "__main__":
    main()
