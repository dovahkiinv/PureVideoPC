package io.github.majusss.purevideo.nativeclient.data

data class StreamLink(
    val id: String,
    val url: String,
    val host: String,
    val language: String = "PL",
    val quality: String = "HD",
    val headers: Map<String, String> = emptyMap(),
    /** True when the host requires its own web player rather than a direct media URL. */
    val webFallback: Boolean = false,
)

data class MediaEpisode(
    val number: Int,
    val title: String,
    val url: String,
    val links: List<StreamLink> = emptyList(),
)

data class MediaSeason(
    val number: Int,
    val episodes: List<MediaEpisode>,
)

data class ProviderDetails(
    val source: MediaSourceRef,
    val title: String,
    val description: String,
    val posterUrl: String,
    val isSeries: Boolean,
    val seasons: List<MediaSeason> = emptyList(),
    val links: List<StreamLink> = emptyList(),
)

data class MediaDetails(
    val item: MediaItem,
    val providers: List<ProviderDetails>,
) {
    val description: String
        get() = providers.firstOrNull { it.description.isNotBlank() }?.description.orEmpty()

    val posterUrl: String
        get() = providers.firstOrNull { it.posterUrl.isNotBlank() }?.posterUrl ?: item.posterUrl
}
