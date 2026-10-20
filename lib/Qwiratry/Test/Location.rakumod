=begin pod

=head1 Qwiratry::Test::Location

Reusable conformance ("contract") tests for L<Qwiratry> location plugins.

A location plugin provides C<Qwiratry::Location::<NAME>::Source> and/or
C<Qwiratry::Location::<NAME>::Destination> classes that inherit the contracts in
L<Qwiratry::Location::Base>. This module asserts, from the outside, that such a
plugin satisfies the shared contract: it is discoverable through the factory,
its operation classes inherit the correct base, its URI scheme resolves to the
backend, it round-trips (when writable and readable), reports missing locations
as C<X::Qwiratry::IO::LocationError>, and works through the C<⮳> / C<⮷>
pipeline operators.

=head1 Synopsis

=begin code
use Test;
use Qwiratry::Test::Location;

my $tmp = $*TMPDIR.add("qwiratry-{$*PID}.txt").absolute;

conforms-to-location-contract(
    backend             => 'File',
    scheme              => 'file',
    sample-location     => $tmp,
    roundtrip-location  => $tmp,
    missing-location    => $*TMPDIR.add("does-not-exist-{$*PID}").absolute,
);

done-testing;
=end code

Network-backed backends should pass C<:needs-network>; those subtests are
skipped unless C<QWIRATRY_TEST_NETWORK> is set, so plugin CI stays hermetic by
default.

=head1 Requires

C<RAKUDO_RAKUAST=1> (inherited from Qwiratry's slang).

=end pod

unit module Qwiratry::Test::Location;

use Test;
use Qwiratry::Location;
use Qwiratry::Location::Base;
use Qwiratry::Query::Slang;
use X::Qwiratry;

#| Assert that the named location backend satisfies the Qwiratry location contract.
#|
#| Capability flags/arguments (all optional except C<:backend>):
#|   :readable / :writable   which operations the backend supports (default: both)
#|   :scheme                 URI scheme that must resolve to this backend
#|   :sample-location        a location string the backend recognises (for factory checks)
#|   :roundtrip-location     writable+readable target: write then read must match
#|   :roundtrip-content      the payload used for the round-trip (default provided)
#|   :missing-location       readable: reading it must throw X::Qwiratry::IO::LocationError
#|   :needs-network          gate live subtests behind the QWIRATRY_TEST_NETWORK env var
#|   :pipeline               also exercise the ⮳ / ⮷ operators (default: True)
sub conforms-to-location-contract(
    Str  :$backend!,
    Bool :$readable = True,
    Bool :$writable = True,
    Str  :$scheme,
    Str  :$sample-location,
    Str  :$roundtrip-location,
    Str  :$roundtrip-content = 'qwiratry-conformance-payload',
    Str  :$missing-location,
    Bool :$needs-network = False,
    Bool :$pipeline = True,
    Str  :$desc = "Qwiratry::Location '$backend' contract",
    --> Bool
) is export {
    # Discovery/factory/scheme checks are offline; only the round-trip and
    # missing-location checks actually touch the backend, so gate just those
    # behind the network opt-in.
    my $live-ok = !$needs-network || ?%*ENV<QWIRATRY_TEST_NETWORK>;
    my $probe = $sample-location // $roundtrip-location // $missing-location;

    subtest $desc => {
        if $readable {
            subtest 'source: discovery, factory, base contract' => {
                ok $backend.lc (elem) Qwiratry::Location.backends(:type<Source>)».lc,
                    "'$backend' is discoverable as a Source backend";
                if $probe.defined {
                    my $impl = Qwiratry::Location.make(:type<Source>, :location($probe));
                    isa-ok $impl, Qwiratry::Location::Base::SourceWalkable,
                        "Source impl inherits Qwiratry::Location::Base::SourceWalkable";
                    can-ok $impl, 'read-walkable', 'Source impl provides read-walkable';
                }
                else {
                    skip 'no :sample-location/:roundtrip-location/:missing-location given', 2;
                }
            }
        }

        if $writable {
            subtest 'destination: discovery, factory, base contract' => {
                ok $backend.lc (elem) Qwiratry::Location.backends(:type<Destination>)».lc,
                    "'$backend' is discoverable as a Destination backend";
                if $probe.defined {
                    my $impl = Qwiratry::Location.make(:type<Destination>, :location($probe));
                    isa-ok $impl, Qwiratry::Location::Base::DestinationWalkable,
                        "Destination impl inherits Qwiratry::Location::Base::DestinationWalkable";
                    can-ok $impl, 'write-walkable', 'Destination impl provides write-walkable';
                }
                else {
                    skip 'no :sample-location/:roundtrip-location/:missing-location given', 2;
                }
            }
        }

        if $scheme.defined {
            subtest "scheme: '$scheme' resolves to '$backend'" => {
                is Qwiratry::Location.backend-name-for-scheme($scheme).lc, $backend.lc,
                    "scheme '$scheme' resolves to backend '$backend'";
                if $probe.defined && $probe.contains('://') {
                    is Qwiratry::Location.backend-name-from-location($probe).lc, $backend.lc,
                        "location '$probe' resolves to backend '$backend'";
                }
            }
        }

        if $writable && $readable && $roundtrip-location.defined && !$live-ok {
            skip 'round-trip needs network (set QWIRATRY_TEST_NETWORK to run)';
        }
        elsif $writable && $readable && $roundtrip-location.defined {
            subtest 'round-trip: write then read returns the same content' => {
                my $sink = Qwiratry::Location.make(:type<Destination>, :location($roundtrip-location));
                my $source = Qwiratry::Location.make(:type<Source>, :location($roundtrip-location));

                # ensure-present (update+:ensure) creates if absent.
                my $returned = $sink.write-walkable(
                    Qwiratry::Location::Base::DestinationMode::update, $roundtrip-location, $roundtrip-content, :ensure);
                is $returned, $roundtrip-content,
                    'write-walkable(update, :ensure) returns the original content for pass-through';
                is $source.read-walkable($roundtrip-location), $roundtrip-content,
                    'read-walkable returns the previously written content';

                # overwrite requires the identity to exist after ensure-present.
                my $overwritten = $sink.write-walkable(
                    Qwiratry::Location::Base::DestinationMode::overwrite, $roundtrip-location, $roundtrip-content ~ '-ow');
                is $overwritten, $roundtrip-content ~ '-ow',
                    'write-walkable(overwrite) replaces existing contents';
                is $source.read-walkable($roundtrip-location), $roundtrip-content ~ '-ow',
                    'read-walkable sees overwritten contents';

                if $pipeline {
                    my $payload = $roundtrip-content ~ '-via-pipeline';
                    $payload ⮷ $roundtrip-location;
                    is (⮳ $roundtrip-location), $payload,
                        '⮷ then ⮳ round-trips through the pipeline operators';
                }
            }
        }

        if $readable && $missing-location.defined && !$live-ok {
            skip 'missing-location check needs network (set QWIRATRY_TEST_NETWORK to run)';
        }
        elsif $readable && $missing-location.defined {
            subtest 'errors: reading a missing location throws LocationError' => {
                my $source = Qwiratry::Location.make(:type<Source>, :location($missing-location));
                throws-like { $source.read-walkable($missing-location) },
                    X::Qwiratry::IO::LocationError,
                    'missing location is reported as X::Qwiratry::IO::LocationError';
            }
        }
    }
    True
}
