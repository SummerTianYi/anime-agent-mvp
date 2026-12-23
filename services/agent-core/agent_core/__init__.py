"""Local Agent Core package."""
import os

# Both must be set before numpy / ctranslate2 are first imported.
# OpenBLAS reserves 32 MB per CPU thread; Core does no heavy linear algebra.
os.environ.setdefault("OPENBLAS_NUM_THREADS", "1")
# With MKL the int8 Whisper model takes about 2 GB more for the same accuracy.
os.environ.setdefault("CT2_USE_MKL", "0")
