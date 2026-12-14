package io.github.majusss.purevideo.nativeclient.data

interface NativeCatalogSource {
    val providerId: String

    suspend fun loadHome(): List<MediaItem>
    suspend fun search(query: String): List<MediaItem>
    suspend fun loadDetails(source: MediaSourceRef): ProviderDetails

    suspend fun loadEpisodeLinks(source: MediaSourceRef, episode: MediaEpisode): List<StreamLink> =
        episode.links
}
