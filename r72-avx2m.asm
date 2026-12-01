; RC5-72 AVX2 core (256-bit ymm vectors), 24 keys per batch
; 3 pipes x 8 lanes. Created by Mix, inspired by Yasuhiro Katsui's AVX2 core.
;
; The arithmetic of a step is the same as in the 16-key AVX2 core. A third
; pipe is added because two chains of dependent steps leave part of the
; vector units idle on current CPUs. Three pipes use all 16 ymm registers:
; 3 A, 9 L, 2 temporaries and the constants 31 and 32.
;
; Keys of a batch differ in the hi byte only. A pipe holds the 8 keys
; hi..hi+7, with hi a multiple of 8, so a pipe never straddles a carry out
; of the hi byte. 24 does not divide 256, so a batch can: a pipe that lies
; beyond the carry takes its precomputed values from the next mid/lo.
;
; S values are stored linearly: step k reads M[k] (the constant P+k*Q for
; k < 26, the value of the previous round otherwise) and writes M[k+26].
; One pointer serves reads and writes and no wrap-around logic is needed.

%use smartalign
ALIGNMODE p6

section .text
BITS 64

[GLOBAL _rc5_72_unit_func_avx2m]
[GLOBAL rc5_72_unit_func_avx2m]

%define RESULT_NOTHING 1
%define RESULT_FOUND   2

%define P         0xB7E15163
%define Q         0x9E3779B9
%define S0_ROTL3  0xBF0A8B1D            ; ROTL3(P)
%define S1_S0     0x15235639            ; P + Q + ROTL3(P)
%define S2_INIT   0xF45044D5            ; P + 2*Q

%define PIPES     3
%define KEYS      (8*PIPES)
%assign E         32*PIPES              ; bytes per S entry (one ymm per pipe)

%assign work_size 0

%macro defidef 2
    %define %1 rsp+%2
%endmacro

%macro defwork 1-2 1
    defidef %1,work_size
    %assign work_size work_size+4*(%2)
%endmacro

; local storage variables - referenced via [RSP+xxx]

%ifdef _WINDOWS
defwork save_xmm6,4
defwork save_xmm7,4
defwork save_xmm8,4
defwork save_xmm9,4
defwork save_xmm10,4
defwork save_xmm11,4
defwork save_xmm12,4
defwork save_xmm13,4
defwork save_xmm14,4
defwork save_xmm15,4
defwork save_rsi,2
defwork save_rdi,2
%endif
defwork save_rbx,2
defwork save_rbp,2
defwork save_r12,2
defwork save_r13,2
defwork save_r14,2
defwork save_r15,2

; Precomputed values of key-schedule steps 0, 1 and the S half of step 2,
; which do not depend on the hi byte. Set 0 belongs to the current mid/lo,
; set 1 to the next one. 8 dwords each.
defwork work_set,16
%define SET_S1      0
%define SET_S2      4
%define SET_L0      8
%define SET_L1      12
%define SET_T2      16                  ; S[2] + L[1], the rotate count of step 2
%define SET_MID     20
%define SET_LO      24

defwork work_hi,4                       ; hi byte of the first key of each pipe
defwork work_setofs,4                   ; 0 or 32: the set each pipe uses
defwork work_batches                    ; batches in this call
defwork work_mask                       ; keys of the batch whose low word matched
defwork work_fL,3                       ; scalar recheck: L
defwork work_fS,26                      ; scalar recheck: S
%assign work_size (work_size + 15) & 0FFFFFFF0h

; Second pool - aligned by 32, referenced via [RBP+xxx]
%assign work_size work_size + 32        ; room to align rbp
%assign work_offset work_size
%assign work_size work_size + 104*E     ; M[0..103]

; "The stack must be aligned by 16 before any call instruction.
; Consequently, the value of the stack pointer is always 8 modulo 16
; at the entry of a procedure." (Agner Fog)
%assign work_size (work_size + 7) & 0FFFFFFF8h
%assign work_size work_size + (8 - work_size % 16)

%define M(k)    (rbp + (k)*E)

;; offsets within the parameter structure
%define RC5_72UnitWork_plainhi  rdi+0
%define RC5_72UnitWork_plainlo  rdi+4
%define RC5_72UnitWork_cipherhi rdi+8
%define RC5_72UnitWork_cipherlo rdi+12
%define RC5_72UnitWork_L0hi     rdi+16
%define RC5_72UnitWork_L0mid    rdi+20
%define RC5_72UnitWork_L0lo     rdi+24
%define RC5_72UnitWork_CMCcount rdi+28
%define RC5_72UnitWork_CMChi    rdi+32
%define RC5_72UnitWork_CMCmid   rdi+36
%define RC5_72UnitWork_CMClo    rdi+40

%define L0hi    r13d
%define L0mid   r14d
%define L0lo    r15d

; Scratch registers, shared by the pipes. A pipe uses them for a few
; instructions at a time and register renaming keeps the pipes independent.
%define T1      ymm0
%define T2      ymm1
%define R31     ymm14
%define R32     ymm15

; Pipe p: A = ymm(2+p), L[j] = ymm(5+3p+j). C and D of the encryption reuse
; the A and L[0] registers, which are dead after the key schedule.
%macro SETREGS 2                ; pipe, delta: RA, RB (L of the previous step), RL (L of this step)
  %assign %%ra 2+%1
  %assign %%rb 5+3*%1+((%2+2) % 3)
  %assign %%rl 5+3*%1+%2
  %xdefine RA ymm %+ %%ra
  %xdefine RB ymm %+ %%rb
  %xdefine RL ymm %+ %%rl
%endmacro

%macro ROTV 2                   ; %1 = ROTL(%1, %2); uses T1, T2
    vpand   T1, %2, R31
    vpsubd  T2, R32, T1
    vpsllvd T1, %1, T1
    vpsrlvd %1, %1, T2
    vpor    %1, %1, T1
%endmacro

%macro SPART 2                  ; pipe, delta: the S half of a step; rax points at M[k] of delta 0
  SETREGS %1, %2
    vpaddd  RA, RA, [rax + %2*E + 32*%1]        ; S of the previous round, ready early
    vpaddd  RA, RA, RB                          ; newest L last
    vpslld  T1, RA, 3
    vpsrld  RA, RA, 29
    vpor    RA, RA, T1
    vmovdqa [rax + (26+%2)*E + 32*%1], RA
%endmacro

%macro LPART 2                  ; pipe, delta: the L half of a step
  SETREGS %1, %2
    vpaddd  T1, RA, RB
    vpaddd  RL, RL, T1
  ROTV RL, T1
%endmacro

%macro HALFROUND 3              ; %1 = ROTL(%1 ^ %2, %2) + %3
    vpxor   %1, %1, %2
  ROTV %1, %2
    vpaddd  %1, %1, %3
%endmacro

; Steps 0, 1 and the S half of step 2 for the mid/lo in r8d/r9d, stored in
; the set at [rsp + %1]. Uses eax, ecx, edx.
%macro PRECOMPUTE 1
    mov     [work_set + %1 + SET_MID], r8d
    mov     [work_set + %1 + SET_LO], r9d
    mov     ecx, r9d
    add     ecx, S0_ROTL3
    rol     ecx, 29                             ; L[0]; the count is S[0] & 31 = 29
    mov     [work_set + %1 + SET_L0], ecx
    mov     eax, ecx
    add     eax, S1_S0
    rol     eax, 3                              ; S[1]
    mov     [work_set + %1 + SET_S1], eax
    add     ecx, eax                            ; S[1] + L[0]
    lea     edx, [r8 + rcx]
    rol     edx, cl                             ; L[1]
    mov     [work_set + %1 + SET_L1], edx
    add     eax, edx
    add     eax, S2_INIT
    rol     eax, 3                              ; S[2]
    mov     [work_set + %1 + SET_S2], eax
    add     edx, eax
    mov     [work_set + %1 + SET_T2], edx       ; S[2] + L[1]
%endmacro

; mid/lo in r8d/r9d one step up in key order (the bytes run the other way round)
%macro NEXT_MIDLO 0
    bswap   r8d
    bswap   r9d
    add     r8d, 1
    adc     r9d, 0
    bswap   r8d
    bswap   r9d
%endmacro

align 16
startseg:
_rc5_72_unit_func_avx2m:
rc5_72_unit_func_avx2m:

    ; The frame is larger than a page: touch the pages in order on the way
    ; down, as stack growth on Windows requires.
%rep work_size / 4096
    sub     rsp, 4096
    test    [rsp], eax
%endrep
    sub     rsp, work_size % 4096

%ifdef _WINDOWS
    vmovdqa [save_xmm6], xmm6
    vmovdqa [save_xmm7], xmm7
    vmovdqa [save_xmm8], xmm8
    vmovdqa [save_xmm9], xmm9
    vmovdqa [save_xmm10], xmm10
    vmovdqa [save_xmm11], xmm11
    vmovdqa [save_xmm12], xmm12
    vmovdqa [save_xmm13], xmm13
    vmovdqa [save_xmm14], xmm14
    vmovdqa [save_xmm15], xmm15
    mov     [save_rsi], rsi
    mov     [save_rdi], rdi
    mov     rdi, rcx
    mov     rsi, rdx
%endif
    mov     [save_rbx], rbx
    mov     [save_rbp], rbp
    mov     [save_r12], r12
    mov     [save_r13], r13
    mov     [save_r14], r14
    mov     [save_r15], r15

    lea     rbp, [rsp+work_offset]
    and     rbp, -32

    mov     eax, [rsi]
    xor     edx, edx
    mov     ecx, KEYS
    div     ecx
    mov     [work_batches], eax
    mov     r10d, eax                   ; batches to go

    mov     L0hi, [RC5_72UnitWork_L0hi]
    mov     L0mid, [RC5_72UnitWork_L0mid]
    mov     L0lo, [RC5_72UnitWork_L0lo]

    vmovdqa R31, [rel .C31]
    vmovdqa R32, [rel .C32]

    ; M[k] = P + k*Q for k < 26, and M[26] = S[0] = ROTL3(P), for all pipes.
    ; They are never overwritten.
    mov     eax, P
    lea     rdx, [M(0)]
    mov     ecx, 26
.fill_constants:
    vmovd   xmm0, eax
    vpbroadcastd T1, xmm0
%assign p 0
%rep PIPES
    vmovdqa [rdx + 32*p], T1
  %assign p p+1
%endrep
    add     eax, Q
    add     rdx, E
    dec     ecx
    jnz     .fill_constants
    mov     eax, S0_ROTL3
    vmovd   xmm0, eax
    vpbroadcastd T1, xmm0
%assign p 0
%rep PIPES
    vmovdqa [M(26) + 32*p], T1
  %assign p p+1
%endrep

    mov     r8d, L0mid
    mov     r9d, L0lo
  PRECOMPUTE 0
  NEXT_MIDLO
  PRECOMPUTE 32

    test    r10d, r10d
    jz      .finished_nothing_done

align 16
.batch:
    ; A = S[2], L[0], L[1] from the pipe's set; L[2] = ROTL(hi + t2, t2)
%assign p 0
%rep PIPES
    lea     eax, [r13 + 8*p]
    mov     edx, eax
    and     eax, 255
    shr     edx, 8                              ; 1 if this pipe lies beyond the carry
    shl     edx, 5
    mov     [work_hi + 4*p], eax
    mov     [work_setofs + 4*p], edx
    lea     r8, [work_set + rdx]
  SETREGS p, 2                                  ; RA = A, RB = L[1], RL = L[2]
    vpbroadcastd T1, [r8 + SET_S1]
    vmovdqa [M(27) + 32*p], T1
    vpbroadcastd RA, [r8 + SET_S2]
    vmovdqa [M(28) + 32*p], RA
    vpbroadcastd RB, [r8 + SET_L1]
    vpbroadcastd RL, [work_hi + 4*p]
    vpaddd  RL, RL, [rel .LANES]
    vpbroadcastd T1, [r8 + SET_T2]
    vpaddd  RL, RL, T1
  ROTV RL, T1
  SETREGS p, 0                                  ; RL = L[0]
    vpbroadcastd RL, [r8 + SET_L0]
  %assign p p+1
%endrep

    ; Steps 3 to 74: 24 passes of 3 steps
    lea     rax, [M(3)]
    mov     ecx, 24
align 32
.pass:
%assign d 0
%rep 3
  %assign p 0
  %rep PIPES
    SPART p, d
    %assign p p+1
  %endrep
  %assign p 0
  %rep PIPES
    LPART p, d
    %assign p p+1
  %endrep
  %assign d d+1
%endrep
    add     rax, 3*E
    dec     ecx
    jnz     .pass

    ; Steps 75 and 76. Step 77 (S[25]) only feeds the high word, which is
    ; recomputed for the rare key whose low word matches; so step 76 needs
    ; no L half either.
%assign p 0
%rep PIPES
    SPART p, 0
  %assign p p+1
%endrep
%assign p 0
%rep PIPES
    LPART p, 0
  %assign p p+1
%endrep
%assign p 0
%rep PIPES
    SPART p, 1
  %assign p p+1
%endrep

    ; Encryption. The final S[i] is M[78+i]. C is in the pipe's A register,
    ; D in its L[0] register.
    vpbroadcastd T1, [RC5_72UnitWork_plainlo]
    vpbroadcastd T2, [RC5_72UnitWork_plainhi]
%assign p 0
%rep PIPES
  SETREGS p, 0
    vpaddd  RA, T1, [M(78) + 32*p]
    vpaddd  RL, T2, [M(79) + 32*p]
  %assign p p+1
%endrep
    lea     rax, [M(80)]
    mov     ecx, 11
align 32
.encrypt:
%assign p 0
%rep PIPES
  SETREGS p, 0
  HALFROUND RA, RL, [rax + 32*p]
  %assign p p+1
%endrep
%assign p 0
%rep PIPES
  SETREGS p, 0
  HALFROUND RL, RA, [rax + E + 32*p]
  %assign p p+1
%endrep
    add     rax, 2*E
    dec     ecx
    jnz     .encrypt
    ; round 12, low word only
%assign p 0
%rep PIPES
  SETREGS p, 0
  HALFROUND RA, RL, [rax + 32*p]
  %assign p p+1
%endrep

    ; Compare the low words of all pipes and take a single branch. Bit n of
    ; the mask is key n of the batch.
    vpbroadcastd T2, [RC5_72UnitWork_cipherlo]
    xor     eax, eax
%assign p 0
%rep PIPES
  SETREGS p, 0
    vpcmpeqd T1, RA, T2
    vmovmskps edx, T1
  %if p > 0
    shl     edx, 8*p
  %endif
    or      eax, edx
  %assign p p+1
%endrep
    test    eax, eax
    jnz     .checkKeys

.nextBatch:
    dec     r10d
    jz      .finished_nothing

    add     r13d, KEYS
    cmp     r13d, 256
    jb      .batch

    ; Carry out of the hi byte: the next mid/lo becomes the current one.
    sub     r13d, 256
    vmovdqu T1, [work_set + 32]
    vmovdqu [work_set], T1
    mov     L0mid, [work_set + SET_MID]
    mov     L0lo, [work_set + SET_LO]
    mov     r8d, L0mid
    mov     r9d, L0lo
  NEXT_MIDLO
  PRECOMPUTE 32
    jmp     .batch

.checkKeys:
    ; Rare path (about one batch in 2^27). Each key whose low word matched
    ; is recomputed in full with scalar code, in key order, as the
    ; reference core would meet them: count it, record it, and stop at the
    ; first one whose high word matches as well.
    mov     [work_mask], eax
.checkNext:
    mov     eax, [work_mask]
    bsf     ebx, eax                            ; ebx = key number in the batch
    btr     eax, ebx
    mov     [work_mask], eax

    mov     eax, ebx
    shr     eax, 3                              ; pipe
    mov     edx, [work_setofs + rax*4]
    mov     r11d, [work_hi + rax*4]
    mov     eax, ebx
    and     eax, 7
    add     r11d, eax                           ; hi of this key
    mov     r8d, [work_set + rdx + SET_MID]
    mov     r9d, [work_set + rdx + SET_LO]

    add     dword [RC5_72UnitWork_CMCcount], 1
    mov     [RC5_72UnitWork_CMChi], r11d
    mov     [RC5_72UnitWork_CMCmid], r8d
    mov     [RC5_72UnitWork_CMClo], r9d

    ; Full key schedule and encryption of the key r11d:r8d:r9d.
    mov     [work_fL], r9d
    mov     [work_fL + 4], r8d
    mov     [work_fL + 8], r11d
    mov     eax, P
    xor     ecx, ecx
.recheck_init:
    mov     [work_fS + rcx*4], eax
    add     eax, Q
    add     ecx, 1
    cmp     ecx, 26
    jb      .recheck_init
    xor     eax, eax                            ; A
    xor     edx, edx                            ; B
    xor     r8d, r8d                            ; i
    xor     r9d, r9d                            ; j
    mov     r11d, 78
.recheck_mix:
    add     eax, edx
    add     eax, [work_fS + r8*4]
    rol     eax, 3
    mov     [work_fS + r8*4], eax               ; A = S[i]
    lea     ecx, [rax + rdx]                    ; A + B
    mov     edx, [work_fL + r9*4]
    add     edx, ecx
    rol     edx, cl
    mov     [work_fL + r9*4], edx               ; B = L[j]
    add     r8d, 1
    cmp     r8d, 26
    jb      .recheck_i_ok
    xor     r8d, r8d
.recheck_i_ok:
    add     r9d, 1
    cmp     r9d, 3
    jb      .recheck_j_ok
    xor     r9d, r9d
.recheck_j_ok:
    sub     r11d, 1
    jnz     .recheck_mix

    mov     eax, [RC5_72UnitWork_plainlo]
    add     eax, [work_fS]
    mov     edx, [RC5_72UnitWork_plainhi]
    add     edx, [work_fS + 4]
    mov     r8d, 2
.recheck_encrypt:
    xor     eax, edx
    mov     ecx, edx
    rol     eax, cl
    add     eax, [work_fS + r8*4]
    xor     edx, eax
    mov     ecx, eax
    rol     edx, cl
    add     edx, [work_fS + r8*4 + 4]
    add     r8d, 2
    cmp     r8d, 26
    jb      .recheck_encrypt

    cmp     edx, [RC5_72UnitWork_cipherhi]
    je      .found
    cmp     dword [work_mask], 0
    jne     .checkNext
    jmp     .nextBatch

.found:
    ; *iterations = keys before the winning one
    mov     eax, [work_batches]
    sub     eax, r10d
    imul    eax, eax, KEYS
    add     eax, ebx
    mov     [rsi], eax

    mov     [RC5_72UnitWork_L0hi], L0hi
    mov     [RC5_72UnitWork_L0mid], L0mid
    mov     [RC5_72UnitWork_L0lo], L0lo
    mov     eax, RESULT_FOUND
    jmp     .finished

.finished_nothing:
    ; The key after the last batch.
    add     r13d, KEYS
    cmp     r13d, 256
    jb      .finished_nothing_done
    sub     r13d, 256
    mov     L0mid, [work_set + 32 + SET_MID]
    mov     L0lo, [work_set + 32 + SET_LO]
.finished_nothing_done:
    mov     [RC5_72UnitWork_L0hi], L0hi
    mov     [RC5_72UnitWork_L0mid], L0mid
    mov     [RC5_72UnitWork_L0lo], L0lo
    mov     eax, RESULT_NOTHING

.finished:

%ifdef _WINDOWS
    vmovdqa xmm6, [save_xmm6]
    vmovdqa xmm7, [save_xmm7]
    vmovdqa xmm8, [save_xmm8]
    vmovdqa xmm9, [save_xmm9]
    vmovdqa xmm10, [save_xmm10]
    vmovdqa xmm11, [save_xmm11]
    vmovdqa xmm12, [save_xmm12]
    vmovdqa xmm13, [save_xmm13]
    vmovdqa xmm14, [save_xmm14]
    vmovdqa xmm15, [save_xmm15]
    mov     rsi, [save_rsi]
    mov     rdi, [save_rdi]
%endif
    mov     rbx, [save_rbx]
    mov     rbp, [save_rbp]
    mov     r12, [save_r12]
    mov     r13, [save_r13]
    mov     r14, [save_r14]
    mov     r15, [save_r15]

    add     rsp, work_size

    vzeroupper
    ret

%ifidn __OUTPUT_FORMAT__, win64
section .rdata align=32
%else
section .rodata align=32
%endif

align 32
.LANES: dd 0, 1, 2, 3, 4, 5, 6, 7
.C31:   times 8 dd 31
.C32:   times 8 dd 32

%ifidn __OUTPUT_FORMAT__, elf64
section .note.GNU-stack noalloc noexec nowrite progbits
%endif
