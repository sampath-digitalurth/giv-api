"""`python -m giv.worker` runs the relay; `python -m giv.worker job <name>` runs one job."""

import sys

from giv.worker.main import job_main, main

if len(sys.argv) > 1 and sys.argv[1] == "job":
    sys.exit(job_main(sys.argv[2:]))
sys.exit(main())
