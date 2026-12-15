// Copyright 2015 The Go Authors. All rights reserved.
// Use of this source code is governed by a BSD-style
// license that can be found in the LICENSE file.
//
// OHOS build overlay: resolve g through this module's C dynamic TLS.
// load_g/save_g normally clobber only R0 and R27. Preserve the other C
// caller-saved GPRs around the native accessor; C preserves R19-R29.

#include "go_asm.h"
#include "go_tls.h"
#include "funcdata.h"
#include "textflag.h"

TEXT runtime·load_g(SB),NOSPLIT,$144-0
	MOVB runtime·iscgo(SB), R0
	CBZ R0, done
	STP (R1, R2), 8(RSP)
	STP (R3, R4), 24(RSP)
	STP (R5, R6), 40(RSP)
	STP (R7, R8), 56(RSP)
	STP (R9, R10), 72(RSP)
	STP (R11, R12), 88(RSP)
	STP (R13, R14), 104(RSP)
	STP (R15, R16), 120(RSP)
	MOVD R17, 136(RSP)
	MOVD runtime·ohosLoadG(SB), R27
	CALL (R27)
	MOVD R0, g
	LDP 8(RSP), (R1, R2)
	LDP 24(RSP), (R3, R4)
	LDP 40(RSP), (R5, R6)
	LDP 56(RSP), (R7, R8)
	LDP 72(RSP), (R9, R10)
	LDP 88(RSP), (R11, R12)
	LDP 104(RSP), (R13, R14)
	LDP 120(RSP), (R15, R16)
	MOVD 136(RSP), R17
done:
	RET

TEXT runtime·save_g(SB),NOSPLIT,$144-0
	MOVB runtime·iscgo(SB), R0
	CBZ R0, done
	STP (R1, R2), 8(RSP)
	STP (R3, R4), 24(RSP)
	STP (R5, R6), 40(RSP)
	STP (R7, R8), 56(RSP)
	STP (R9, R10), 72(RSP)
	STP (R11, R12), 88(RSP)
	STP (R13, R14), 104(RSP)
	STP (R15, R16), 120(RSP)
	MOVD R17, 136(RSP)
	MOVD runtime·ohosSaveG(SB), R27
	MOVD g, R0
	CALL (R27)
	LDP 8(RSP), (R1, R2)
	LDP 24(RSP), (R3, R4)
	LDP 40(RSP), (R5, R6)
	LDP 56(RSP), (R7, R8)
	LDP 72(RSP), (R9, R10)
	LDP 88(RSP), (R11, R12)
	LDP 104(RSP), (R13, R14)
	LDP 120(RSP), (R15, R16)
	MOVD 136(RSP), R17
done:
	RET

// No initial-exec TLS symbol is referenced by this runtime.
GLOBL runtime·tls_g(SB), NOPTR, $8
