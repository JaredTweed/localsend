import os
import signal
import subprocess
import sys

seconds = int(sys.argv[1])
with subprocess.Popen(sys.argv[2:], start_new_session=True) as process:
    try:
        sys.exit(process.wait(timeout=seconds))
    except subprocess.TimeoutExpired:
        print(f"::error::No exit after {seconds} seconds for {sys.argv[2]}", flush=True)
        subprocess.run(["ps", "-Ao", "pid,ppid,etime,comm"], check=False)
        os.killpg(process.pid, signal.SIGTERM)
        try:
            process.wait(timeout=8)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGKILL)
        sys.exit(124)
