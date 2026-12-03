use strict;
use warnings;
use lib 'lib';
use lib $ENV{KELIVELA_OPEN_SDK_PATH} . '/lib';
use KelivelaOpen;
use Praxo::Adapters::Kelivela;
use JSON::PP ();
use MIME::Base64 qw(encode_base64 decode_base64);

my %files;
my $closed = 0;
my $transport = sub {
    my ($method, $url, $headers, $body) = @_;
    my ($path, $query) = $url =~ m{/sandbox/v1([^?]*)(?:\?(.*))?$};
    my %query = map { split /=/, $_, 2 } split /&/, ($query // '');
    my $target = $query{path} // '';
    my $send = sub {
        my ($status, $payload) = @_;
        ($status, defined $payload ? JSON::PP->new->canonical->encode($payload) : '')
    };
    return $send->(202, { id => 'sbx-demo', state => 'creating' })
        if $path eq '/sandboxes';
    return $send->(200, { id => 'sbx-demo', state => $closed ? 'closed' : 'ready' })
        if $path eq '/sandboxes/sbx-demo';
    if ($path =~ m{/files$}) {
        if ($method eq 'PUT') {
            $files{$target} = decode_base64(
                JSON::PP->new->decode($body)->{contentBase64});
            return $send->(200, {
                path => $target, name => $target, size => length($files{$target}),
            });
        }
        if ($method eq 'DELETE') {
            delete $files{$target};
            return $send->(204, undef);
        }
        return $send->(200, {
            path => $target, name => $target,
            contentBase64 => encode_base64($files{$target}, ''),
        });
    }
    return $send->(200, { entries => [
        map { { path => $_, name => $_ } } keys %files,
    ] }) if $path =~ m{/entries$};
    return $send->(202, {
        id => 'op-demo', sandboxId => 'sbx-demo',
        kind => 'command', state => 'queued',
    }) if $path =~ m{/operations$};
    return $send->(200, {
        id => 'op-demo', sandboxId => 'sbx-demo', kind => 'command',
        state => 'succeeded', exitCode => 0, stdout => "ok\n",
    }) if $path =~ m{/operations/};
    return $send->(200, { id => 'sbx-demo', state => 'closed' })
        if $path =~ m{/close$} && ++$closed;
    return $send->(404, { error => { code => 'NOT_FOUND' } });
};

my $client = KelivelaOpen->new('http://127.0.0.1:18080', 'demo-token', $transport);
my $session = bless {
    client => $client, sandbox => { id => 'sbx-demo' }, cleanup => 'destroy',
}, 'Praxo::Adapters::Kelivela';
my %tools = map { $_->name => $_ } $session->tools;
die 'tools' unless join(',', sort keys %tools)
    eq 'fs.delete,fs.execute,fs.list,fs.read,fs.write';
$tools{'fs.write'}->invoke({ path => 'notes.txt', content => 'hello from KELIVELA' });
die 'read' unless $tools{'fs.read'}->invoke({ path => 'notes.txt' })->{content}
    eq 'hello from KELIVELA';
die 'list' unless scalar @{ $tools{'fs.list'}->invoke({})->{entries} } == 1;
die 'execute' unless $tools{'fs.execute'}->invoke({
    command => ['sh', '-c', 'printf ok'] })->{stdout} eq "ok\n";
$session->close;
die 'close' unless $closed;
print "kelivela example: ok\n";
