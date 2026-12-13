// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

/// Byte layout of a `solana-qsim` circuit: opcode, qubit indexes, then little-endian u32 turns.
/// The hash chain is sha256(previous || gate bytes), starting from 32 zero bytes. That matches the Rust program.
library CircuitLib {
    uint8 internal constant HASH_MAX_QUBITS = 11;

    error TooManyQubits();
    error Truncated();
    error UnknownGate(uint8 op);
    error QubitOutOfRange(uint8 q);
    error RepeatedQubit(uint8 q);
    error RotationNotPorted(uint8 op);

    function circuitHash(uint8 n, bytes calldata circuit) internal pure returns (bytes32 hash) {
        uint256 i;
        while (i < circuit.length) {
            (uint256 used,) = _step(n, circuit, i, false);
            hash = sha256(abi.encodePacked(hash, circuit[i:i + used]));
            i += used;
        }
    }

    /// Applies the circuit from |0…0⟩. Rotation opcodes (Rx, Ry, Rz, P, U, Cp) revert.
    /// Those bytes still hash. The Taylor series for their angles is not in this skeleton.
    function probabilities(uint8 n, bytes calldata circuit) internal pure returns (uint64[] memory probs) {
        if (n < 1 || n > 8) revert TooManyQubits();
        uint256 dim = 1 << uint256(n);
        int256[] memory re = new int256[](dim);
        int256[] memory im = new int256[](dim);
        re[0] = int256(1) << 30;

        uint256 i;
        while (i < circuit.length) {
            (uint256 used, uint8 op) = _step(n, circuit, i, true);
            _apply(re, im, n, op, circuit, i);
            i += used;
        }

        probs = new uint64[](dim);
        for (uint256 k = 0; k < dim; k++) {
            probs[k] = uint64(uint256(re[k] * re[k] + im[k] * im[k]));
        }
    }

    function _step(uint8 n, bytes calldata circuit, uint256 i, bool rejectRotation)
        private
        pure
        returns (uint256 used, uint8 op)
    {
        if (n < 1 || n > HASH_MAX_QUBITS) revert TooManyQubits();
        if (i >= circuit.length) revert Truncated();
        op = uint8(circuit[i]);
        uint256 qubits;
        bool rotation;
        (used, qubits, rotation) = _shape(op);
        if (rejectRotation && rotation) revert RotationNotPorted(op);
        if (i + used > circuit.length) revert Truncated();
        _qubits(n, circuit, i, qubits);
    }

    function _shape(uint8 op) private pure returns (uint256 used, uint256 qubits, bool rotation) {
        if (op <= 0x08) return (2, 1, false);
        if (op >= 0x10 && op <= 0x13) return (6, 1, true);
        if (op == 0x14) return (14, 1, true);
        if (op <= 0x22 && op >= 0x20) return (3, 2, false);
        if (op == 0x23) return (7, 2, true);
        if (op == 0x30) return (4, 3, false);
        revert UnknownGate(op);
    }

    function _qubits(uint8 n, bytes calldata circuit, uint256 i, uint256 qubits) private pure {
        uint8 q0 = uint8(circuit[i + 1]);
        if (q0 >= n) revert QubitOutOfRange(q0);
        if (qubits == 1) return;
        uint8 q1 = uint8(circuit[i + 2]);
        if (q1 >= n) revert QubitOutOfRange(q1);
        if (q1 == q0) revert RepeatedQubit(q1);
        if (qubits == 2) return;
        uint8 q2 = uint8(circuit[i + 3]);
        if (q2 >= n) revert QubitOutOfRange(q2);
        if (q2 == q0 || q2 == q1) revert RepeatedQubit(q2);
    }

    function _apply(int256[] memory re, int256[] memory im, uint8 n, uint8 op, bytes calldata circuit, uint256 i)
        private
        pure
    {
        if (op <= 0x08) {
            _one(re, im, n, uint8(circuit[i + 1]), op);
            return;
        }
        uint8 a = uint8(circuit[i + 1]);
        uint8 b = uint8(circuit[i + 2]);
        if (op == 0x20) _cx(re, im, n, a, b);
        else if (op == 0x21) _cz(re, im, n, a, b);
        else if (op == 0x22) _swap(re, im, n, a, b);
        else if (op == 0x30) _ccx(re, im, n, a, b, uint8(circuit[i + 3]));
    }

    function _one(int256[] memory re, int256[] memory im, uint8 n, uint8 q, uint8 op) private pure {
        uint256 bit = 1 << uint256(q);
        uint256 len = 1 << uint256(n);
        for (uint256 a = 0; a < len; a++) {
            if ((a & bit) != 0) continue;
            uint256 b = a | bit;
            if (op == 0x00) _h(re, im, a, b);
            else if (op == 0x01) _swapAmp(re, im, a, b);
            else if (op == 0x02) _y(re, im, a, b);
            else if (op == 0x03) _neg(re, im, b);
            else if (op == 0x04) _mulI(re, im, b);
            else if (op == 0x05) _mulNegI(re, im, b);
            else if (op == 0x06) _phase(re, im, b, FRAC, FRAC);
            else if (op == 0x07) _phase(re, im, b, FRAC, -FRAC);
            else if (op == 0x08) _sx(re, im, a, b);
        }
    }

    int256 private constant HALF = int256(1) << 29;
    int256 private constant FRAC = 759250125;
    int256 private constant QUARTER = int256(1) << 29;

    function _mul(int256 a, int256 b) private pure returns (int256) {
        return (a * b + HALF) >> 30;
    }

    function _h(int256[] memory re, int256[] memory im, uint256 a, uint256 b) private pure {
        int256 ar = re[a];
        int256 ai = im[a];
        int256 br = re[b];
        int256 bi = im[b];
        re[a] = _mul(ar + br, FRAC);
        im[a] = _mul(ai + bi, FRAC);
        re[b] = _mul(ar - br, FRAC);
        im[b] = _mul(ai - bi, FRAC);
    }

    function _swapAmp(int256[] memory re, int256[] memory im, uint256 a, uint256 b) private pure {
        (re[a], re[b]) = (re[b], re[a]);
        (im[a], im[b]) = (im[b], im[a]);
    }

    function _neg(int256[] memory re, int256[] memory im, uint256 b) private pure {
        re[b] = -re[b];
        im[b] = -im[b];
    }

    function _mulI(int256[] memory re, int256[] memory im, uint256 b) private pure {
        int256 r = re[b];
        re[b] = -im[b];
        im[b] = r;
    }

    function _mulNegI(int256[] memory re, int256[] memory im, uint256 b) private pure {
        int256 r = re[b];
        re[b] = im[b];
        im[b] = -r;
    }

    function _phase(int256[] memory re, int256[] memory im, uint256 b, int256 cr, int256 ci) private pure {
        int256 r = re[b];
        int256 m = im[b];
        re[b] = (r * cr - m * ci + HALF) >> 30;
        im[b] = (r * ci + m * cr + HALF) >> 30;
    }

    function _y(int256[] memory re, int256[] memory im, uint256 a, uint256 b) private pure {
        int256 ar = re[a];
        int256 ai = im[a];
        int256 br = re[b];
        int256 bi = im[b];
        re[a] = bi;
        im[a] = -br;
        re[b] = -ai;
        im[b] = ar;
    }

    function _sx(int256[] memory re, int256[] memory im, uint256 a, uint256 b) private pure {
        int256 ar = re[a];
        int256 ai = im[a];
        int256 br = re[b];
        int256 bi = im[b];
        (re[a], im[a]) = _mulAdd(QUARTER, QUARTER, ar, ai, QUARTER, -QUARTER, br, bi);
        (re[b], im[b]) = _mulAdd(QUARTER, -QUARTER, ar, ai, QUARTER, QUARTER, br, bi);
    }

    function _mulAdd(
        int256 ar,
        int256 ai,
        int256 xr,
        int256 xi,
        int256 br,
        int256 bi,
        int256 yr,
        int256 yi
    ) private pure returns (int256 re, int256 im) {
        int256 reAcc = ar * xr - ai * xi + br * yr - bi * yi;
        int256 imAcc = ar * xi + ai * xr + br * yi + bi * yr;
        re = (reAcc + HALF) >> 30;
        im = (imAcc + HALF) >> 30;
    }

    function _cx(int256[] memory re, int256[] memory im, uint8 n, uint8 c, uint8 t) private pure {
        uint256 cb = 1 << uint256(c);
        uint256 tb = 1 << uint256(t);
        uint256 len = 1 << uint256(n);
        for (uint256 i = 0; i < len; i++) {
            if ((i & cb) == 0 || (i & tb) != 0) continue;
            _swapAmp(re, im, i, i | tb);
        }
    }

    function _cz(int256[] memory re, int256[] memory im, uint8 n, uint8 a, uint8 b) private pure {
        uint256 both = (1 << uint256(a)) | (1 << uint256(b));
        uint256 len = 1 << uint256(n);
        for (uint256 i = 0; i < len; i++) {
            if ((i & both) == both) _neg(re, im, i);
        }
    }

    function _swap(int256[] memory re, int256[] memory im, uint8 n, uint8 a, uint8 b) private pure {
        uint256 ab = 1 << uint256(a);
        uint256 bb = 1 << uint256(b);
        uint256 len = 1 << uint256(n);
        for (uint256 i = 0; i < len; i++) {
            if ((i & ab) != 0 || (i & bb) == 0) continue;
            _swapAmp(re, im, i, i ^ ab ^ bb);
        }
    }

    function _ccx(int256[] memory re, int256[] memory im, uint8 n, uint8 c1, uint8 c2, uint8 t) private pure {
        uint256 controls = (1 << uint256(c1)) | (1 << uint256(c2));
        uint256 tb = 1 << uint256(t);
        uint256 len = 1 << uint256(n);
        for (uint256 i = 0; i < len; i++) {
            if ((i & controls) != controls || (i & tb) != 0) continue;
            _swapAmp(re, im, i, i | tb);
        }
    }
}
