import os

/// Instruments'ta "Points of Interest" ve "os_signpost" altında görünen ölçüm aralıkları.
/// Aralık açıkken maliyeti çok düşüktür; Instruments bağlı değilken neredeyse sıfırdır.
let perf = OSSignposter(subsystem: "io.github.biggypanda.openleaf", category: .pointsOfInterest)
