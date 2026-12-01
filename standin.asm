; Stand-ins with the same stack use as the AVX-512 core's Windows prologue, for CPUs without AVX-512.
; frame_bad:  sub rsp, 6968, then the first write is at [rsp] (the lowest address), as r72-avx512z.asm does.
; frame_good: the same frame, reached a page at a time with a touch per page, as r72-avx2m.asm does.

section .text
BITS 64

[GLOBAL frame_bad]
[GLOBAL frame_good]

%define FRAME 6968

frame_bad:
    sub     rsp, FRAME
    vmovdqa [rsp], xmm6
    vmovdqa xmm6, [rsp]
    add     rsp, FRAME
    xor     eax, eax
    ret

frame_good:
%rep FRAME / 4096
    sub     rsp, 4096
    test    [rsp], eax
%endrep
    sub     rsp, FRAME % 4096
    vmovdqa [rsp], xmm6
    vmovdqa xmm6, [rsp]
    add     rsp, FRAME
    xor     eax, eax
    ret

; Larger frames written lowest address first, and touches below rsp without moving it.
[GLOBAL frame_bad_16k]
[GLOBAL frame_bad_64k]
[GLOBAL frame_bad_256k]
[GLOBAL below_rsp_4k]
[GLOBAL below_rsp_16k]

%macro BADFRAME 2
%1:
    sub     rsp, %2
    vmovdqa [rsp], xmm6
    vmovdqa xmm6, [rsp]
    add     rsp, %2
    xor     eax, eax
    ret
%endmacro

BADFRAME frame_bad_16k, 16384
BADFRAME frame_bad_64k, 65536
BADFRAME frame_bad_256k, 262144

below_rsp_4k:
    mov     eax, [rsp - 8192]
    xor     eax, eax
    ret

below_rsp_16k:
    mov     eax, [rsp - 20480]
    xor     eax, eax
    ret

; Frame of rcx bytes (rcx = 8 mod 16), written lowest address first.
[GLOBAL frame_n]
frame_n:
    sub     rsp, rcx
    vmovdqa [rsp], xmm6
    vmovdqa xmm6, [rsp]
    add     rsp, rcx
    xor     eax, eax
    ret
