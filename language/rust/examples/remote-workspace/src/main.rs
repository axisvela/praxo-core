mod base64_codec;
mod client;
mod scenario;

fn main() {
    std::process::exit(scenario::run_cli());
}