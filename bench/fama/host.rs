use fama_common::Formatter;
use fama_dart::FORMATTER;
use std::env;
use std::fs;
use std::io::{self, Write};
use std::path::Path;
use std::time::Instant;

// Build the same example twice to measure the formatter's linked contribution.
const CONTROL: bool = option_env!("FAMA_LINK_CONTROL").is_some();

fn rss_kib() -> u64 {
    fs::read_to_string("/proc/self/status")
        .unwrap()
        .lines()
        .find_map(|line| {
            line.strip_prefix("VmRSS:")
                .map(|s| s.split_whitespace().next().unwrap().parse().unwrap())
        })
        .unwrap()
}

fn main() {
    let args: Vec<_> = env::args().collect();
    let dir = Path::new(&args[1]);
    let batch = args[2] == "batch";
    let repeat: usize = args[3].parse().unwrap();
    let count = if batch { 64 } else { 1 };
    let load = |part: &str| -> Vec<String> {
        (0..count)
            .map(|i| fs::read_to_string(dir.join(part).join(format!("{i:02}.dart"))).unwrap())
            .collect()
    };
    let inputs = load("input");
    let expected = load(if CONTROL { "input" } else { "expected" });
    let sources: Vec<&str> = inputs.iter().map(String::as_str).collect();
    assert!(CONTROL || FORMATTER.supports_batch() && FORMATTER.batch_is_parallel());
    println!("ready {}", rss_kib());
    io::stdout().flush().unwrap();
    for _ in 0..repeat {
        let start = Instant::now();
        let output = if CONTROL {
            sources.iter().map(|s| Ok(s.to_string())).collect()
        } else if batch {
            FORMATTER.format_batch(&sources)
        } else {
            vec![FORMATTER.format(sources[0], Path::new("00.dart"))]
        };
        let elapsed = start.elapsed().as_nanos();
        assert_eq!(output.len(), expected.len());
        for (slot, result) in output.into_iter().enumerate() {
            let actual = result.unwrap_or_else(|error| panic!("slot {slot}: {error}"));
            let want = expected[slot].as_bytes();
            if actual.as_bytes() != want {
                let offset = actual
                    .bytes()
                    .zip(want.iter().copied())
                    .position(|(got, expected)| got != expected)
                    .unwrap_or(actual.len().min(want.len()));
                fs::write(dir.join(format!("mismatch-{slot:02}.dart")), &actual).unwrap();
                panic!(
                    "slot {slot} differs at byte {offset}, got {} bytes, expected {}",
                    actual.len(),
                    want.len()
                );
            }
        }
        println!("sample {} {}", elapsed, rss_kib());
    }
}
