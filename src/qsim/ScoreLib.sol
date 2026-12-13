// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

struct Count {
    uint32 outcome;
    uint32 count;
}

struct Score {
    uint64 shots;
    uint32 outcomes;
    uint32 fidelityPpm;
    uint32 tvdPpm;
    int64 xebPpm;
}

/// Hellinger fidelity, total variation, and linear XEB.
/// Same integer formula as `solana-qsim` `score_amplitudes`. 1_000_000 ppm is a perfect match.
/// `probQ60[i]` is the ideal probability of basis state i, in Q60 (1 << 60 = 1).
library ScoreLib {
    uint256 internal constant ONE_Q60 = 1 << 60;

    error BadCounts();
    error BadState();

    function score(uint8 n, uint64[] memory probQ60, Count[] calldata counts) internal pure returns (Score memory s) {
        uint256 dim = 1 << uint256(n);
        if (probQ60.length != dim) revert BadState();
        if (counts.length == 0) revert BadCounts();

        uint256 shots;
        for (uint256 i = 0; i < counts.length; i++) {
            if (i > 0 && counts[i - 1].outcome >= counts[i].outcome) revert BadCounts();
            if (uint256(counts[i].outcome) >= dim) revert BadCounts();
            shots += counts[i].count;
        }
        if (shots == 0) revert BadCounts();

        uint256 bc;
        uint256 absDiff;
        uint256 pSeen;
        uint256 weighted;
        for (uint256 i = 0; i < counts.length; i++) {
            uint256 p = probQ60[counts[i].outcome];
            uint256 q = (uint256(counts[i].count) << 60) / shots;
            bc += _isqrt(p) * _isqrt(q);
            absDiff += p > q ? p - q : q - p;
            pSeen += p;
            weighted += uint256(counts[i].count) * p;
        }
        uint256 unseen = ONE_Q60 > pSeen ? ONE_Q60 - pSeen : 0;
        uint256 tvd = (absDiff + unseen) / 2;
        if (bc > ONE_Q60) bc = ONE_Q60;
        uint256 fidelity = (bc * bc) >> 60;
        uint256 meanP = weighted / shots;
        int256 xeb = (int256(meanP << n) - int256(ONE_Q60)) * 1_000_000 / int256(ONE_Q60);

        s.shots = uint64(shots);
        s.outcomes = uint32(counts.length);
        s.fidelityPpm = uint32(_ppm(fidelity));
        s.tvdPpm = uint32(_ppm(tvd > ONE_Q60 ? ONE_Q60 : tvd));
        s.xebPpm = int64(xeb);
    }

    function _ppm(uint256 x) private pure returns (uint256) {
        return (x * 1_000_000 + (ONE_Q60 >> 1)) >> 60;
    }

    /// Floor square root. Same Newton start as `solana-qsim` `isqrt` on a u64 value.
    function _isqrt(uint256 n) private pure returns (uint256 x) {
        if (n < 2) return n;
        uint256 bits;
        uint256 t = n;
        while (t != 0) {
            bits++;
            t >>= 1;
        }
        x = 1 << ((bits + 1) / 2);
        while (true) {
            uint256 y = (x + n / x) / 2;
            if (y >= x) return x;
            x = y;
        }
    }
}
