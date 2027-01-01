#!/usr/bin/perl
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 Mateo M. Additional terms apply: see ADDITIONAL-TERMS.md.

# Writes a small SoundFont 2 file to stdout. Its only instrument plays a
# square wave. The names are those of the SoundFont 2.04 specification.
use strict;
use warnings;

sub chunk {
    my ($name, $data) = @_;
    return $name . pack('V', length $data) . $data . ("\0" x (length($data) % 2));
}

my $loop = 100;
my $loops = 100;
my $wave = pack('s<*', ((12000) x ($loop / 2), (-12000) x ($loop / 2)) x $loops);
my ($sample_modes, $instrument, $sample_id) = (54, 41, 53);

binmode STDOUT;
print chunk('RIFF', 'sfbk'
    . chunk('LIST', 'INFO' . chunk('ifil', pack('v2', 2, 4)) . chunk('isng', "EMU8000\0") . chunk('INAM', "Test\0\0"))
    . chunk('LIST', 'sdta' . chunk('smpl', $wave . "\0" x 92))
    . chunk('LIST', 'pdta'
        . chunk('phdr', pack('a20v3V3', 'Test', 0, 0, 0, 0, 0, 0) . pack('a20v3V3', 'EOP', 0, 0, 1, 0, 0, 0))
        . chunk('pbag', pack('v*', 0, 0, 1, 0))
        . chunk('pmod', "\0" x 10)
        . chunk('pgen', pack('v*', $instrument, 0, 0, 0))
        . chunk('inst', pack('a20v', 'Test', 0) . pack('a20v', 'EOI', 1))
        . chunk('ibag', pack('v*', 0, 0, 2, 0))
        . chunk('imod', "\0" x 10)
        . chunk('igen', pack('v*', $sample_modes, 1, $sample_id, 0, 0, 0))
        . chunk('shdr', pack('a20V5Ccvv', 'Test', 0, $loop * $loops, $loop, $loop * ($loops - 1), 44100, 69, 0, 0, 1)
            . pack('a20V5Ccvv', 'EOS', (0) x 9))));
