#!/usr/bin/env python3
"""Stand-in for nvidia-smi, so the check and the monitoring stack can be tested without a GPU.

It prints the CSV that `nvidia-smi --query-gpu=... --format=csv,noheader,nounits` would.
  FAKE_NVIDIA_SMI_OUTPUT  print this instead of the default healthy laptop GPU
  FAKE_NVIDIA_SMI_EXIT    exit with this code (e.g. 9 = driver not loaded)
  FAKE_GPU_TEMP           temperature for the default GPU (default 46)
"""
import os
import sys

code = int(os.environ.get("FAKE_NVIDIA_SMI_EXIT", "0"))
if code:
    print("NVIDIA-SMI has failed because it couldn't communicate with the NVIDIA driver.")
    sys.exit(code)

temp = os.environ.get("FAKE_GPU_TEMP", "46")
default = (f"0, NVIDIA GeForce RTX 3060 Laptop GPU, GPU-0f1e2d3c-4b5a-6978-8091-a2b3c4d5e6f7, "
           f"566.36, {temp}, 3, 210, 6144, 12.50, 80.00, [N/A]")
print(os.environ.get("FAKE_NVIDIA_SMI_OUTPUT", default))
