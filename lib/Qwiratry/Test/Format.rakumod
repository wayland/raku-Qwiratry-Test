=begin pod

=head1 Qwiratry::Test::Format

Reusable conformance ("contract") tests for L<Qwiratry> format plugins.

A format plugin provides C<Qwiratry::Format::<NAME>::Parse> and/or
C<Qwiratry::Format::<NAME>::Render> classes that inherit the contracts in
L<Qwiratry::Format::Base>. This module asserts, from the outside, that such a
plugin satisfies the shared contract: it is discoverable through the factory,
its operation classes inherit the correct base, C<parse-walkable>/C<render-walkable>
behave, the format round-trips when it claims to be lossless, and it works through
the C<↱> / C<↴> pipeline operators.

=head1 Synopsis

=begin code
use Test;
use Qwiratry::Test::Format;

conforms-to-format-contract(
    format        => 'JSON',
    parse-samples => [ '{"a":1}', '[1,2,3]' ],
    render-values => [ { :a(1) }, [1, 2, 3] ],
    :lossless,
);

done-testing;
=end code

The one required argument is C<:format>. Everything else is capability-driven:
supply only the samples/flags that apply to the format under test.

=head1 Requires

C<RAKUDO_RAKUAST=1> (inherited from Qwiratry's slang). Pipeline checks exercise
the C<↱> / C<↴> operators.

=end pod

unit module Qwiratry::Test::Format;

use Test;
use Qwiratry::Format;
use Qwiratry::Format::Base;
use Qwiratry::Query::Slang;
use X::Qwiratry;

#| Assert that the named format plugin satisfies the Qwiratry format contract.
#|
#| Capability flags/arguments (all optional except C<:format>):
#|   :parse / :render        which operations the format supports (default: both)
#|   :parse-samples          text inputs that must parse without error
#|   :render-values          data values that must render to a Str
#|   :lossless               parse∘render∘parse must equal parse (per sample)
#|   :invalid-samples        text inputs that must throw on parse
#|   :pipeline               also exercise the ↱ / ↴ operators (default: True)
sub conforms-to-format-contract(
    Str  :$format!,
    Bool :$parse = True,
    Bool :$render = True,
         :@parse-samples,
         :@render-values,
         :@invalid-samples,
    Bool :$lossless = False,
    Bool :$pipeline = True,
    Str  :$desc = "Qwiratry::Format '$format' contract",
) is export {
    subtest $desc => {
        if $parse {
            subtest 'parse: discovery, factory, base contract' => {
                ok $format.lc (elem) Qwiratry::Format.formats(:type<Parse>)».lc,
                    "'$format' is discoverable as a Parse format";
                my $impl = Qwiratry::Format.make(:type<Parse>, :format($format));
                isa-ok $impl, Qwiratry::Format::Base::ParseWalkable,
                    "Parse impl inherits Qwiratry::Format::Base::ParseWalkable";
                can-ok $impl, 'parse-walkable', 'Parse impl provides parse-walkable';
            }
        }

        if $render {
            subtest 'render: discovery, factory, base contract' => {
                ok $format.lc (elem) Qwiratry::Format.formats(:type<Render>)».lc,
                    "'$format' is discoverable as a Render format";
                my $impl = Qwiratry::Format.make(:type<Render>, :format($format));
                isa-ok $impl, Qwiratry::Format::Base::RenderWalkable,
                    "Render impl inherits Qwiratry::Format::Base::RenderWalkable";
                can-ok $impl, 'render-walkable', 'Render impl provides render-walkable';
            }
        }

        if $parse && @parse-samples {
            subtest 'parse: samples produce defined data' => {
                my $impl = Qwiratry::Format.make(:type<Parse>, :format($format));
                for @parse-samples -> $sample {
                    my $data;
                    lives-ok { $data = $impl.parse-walkable($sample) },
                        "parses sample: {$sample.raku}";
                    ok $data.defined, "parsed data is defined: {$sample.raku}";
                }
            }
        }

        if $render && @render-values {
            subtest 'render: values produce Str output' => {
                my $impl = Qwiratry::Format.make(:type<Render>, :format($format));
                for @render-values -> $value {
                    my $text;
                    lives-ok { $text = $impl.render-walkable($value) },
                        "renders value: {$value.raku}";
                    isa-ok $text, Str, "render returns Str for {$value.raku}";
                }
            }
        }

        if $lossless && $parse && $render && @parse-samples {
            subtest 'lossless: parse∘render∘parse == parse' => {
                my $parser = Qwiratry::Format.make(:type<Parse>, :format($format));
                my $renderer = Qwiratry::Format.make(:type<Render>, :format($format));
                for @parse-samples -> $sample {
                    my $once = $parser.parse-walkable($sample);
                    my $twice = $parser.parse-walkable($renderer.render-walkable($once));
                    is-deeply $twice, $once,
                        "round-trips without loss: {$sample.raku}";
                }
            }
        }

        if $pipeline && $parse && @parse-samples {
            subtest 'pipeline: ↱ parse operator matches direct parse' => {
                my $parser = Qwiratry::Format.make(:type<Parse>, :format($format));
                for @parse-samples -> $sample {
                    is-deeply ($sample ↱ $format), $parser.parse-walkable($sample),
                        "↱ matches parse for {$sample.raku}";
                }
            }
        }

        if $pipeline && $render && @render-values {
            subtest 'pipeline: ↴ render operator matches direct render' => {
                my $renderer = Qwiratry::Format.make(:type<Render>, :format($format));
                for @render-values -> $value {
                    my $via-op = $value ↴ $format;
                    # RenderPull formats return an Iterator of text chunks.
                    if $via-op ~~ Iterator {
                        my $joined = '';
                        until (my $chunk := $via-op.pull-one) =:= IterationEnd {
                            $joined ~= $chunk.Str;
                        }
                        $via-op = $joined;
                    }
                    is $via-op, $renderer.render-walkable($value),
                        "↴ matches render for {$value.raku}";
                }
            }
        }

        if $parse && @invalid-samples {
            subtest 'parse: invalid input is rejected' => {
                my $parser = Qwiratry::Format.make(:type<Parse>, :format($format));
                for @invalid-samples -> $sample {
                    dies-ok { $parser.parse-walkable($sample) },
                        "rejects invalid input: {$sample.raku}";
                }
            }
        }
    }
}
