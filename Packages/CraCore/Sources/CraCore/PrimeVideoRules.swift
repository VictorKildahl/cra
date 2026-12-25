/// Prime Video's ads on Safari's engine. The lists' Prime rules edit the DASH manifest Chromium's player fetches
/// (xml-prune); Safari's player reads an HLS playlist itself, with the ads as segments filed under `/interstitial/`, so
/// Cra's own `hls-skip` jumps over them. It runs where those lists do: with uBlock filters on (Strict). Prime plays on
/// amazon.* too, beside the shop's own HLS videos, which come from m.media-amazon.com/images/ and are left alone.
public enum PrimeVideoRules {
    public static func lines(subscribed: [String]) -> [String] {
        subscribed.contains(DesktopFilterList.ublockFiltersAddress)
            ? ["primevideo.com,amazon.*##+js(hls-skip, /interstitial/, m.media-amazon.com/images/)"] : []
    }
}
