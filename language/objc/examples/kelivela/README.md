# KELIVELA Sandbox

The Objective-C Core exposes `PXRKelivelaConfigCreate`, `PXRKelivelaOpen`,
`PXRKelivelaAttach`, `PXRKelivelaRead`, `PXRKelivelaWrite`, `PXRKelivelaList`,
`PXRKelivelaDelete`, `PXRKelivelaExecute`, `PXRKelivelaTools`, and
`PXRKelivelaClose` in `language/objc/src/PraxoKelivela.h`.

The runnable deterministic walkthrough is the adapter test:

```bash
python language/objc/run-tests.py
```

The test uses an in-process transport. Do not compile locally if endpoint
protection blocks new executables.

The adapter does not certify isolation or provide live-provider evidence.
