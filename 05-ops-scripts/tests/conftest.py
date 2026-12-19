import sys
from pathlib import Path

# Make the scripts in 05-ops-scripts importable from the tests
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
