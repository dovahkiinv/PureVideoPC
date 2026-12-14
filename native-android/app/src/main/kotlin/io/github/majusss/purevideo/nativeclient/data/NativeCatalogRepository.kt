package io.github.majusss.purevideo.nativeclient.data

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import java.security.MessageDigest
import java.text.Normalizer
import java.util.Locale

class NativeCatalogRepository(
    accounts: AccountStore,
    customSources: CustomSourceStore,
    private val providers: List<NativeCatalogSource> = listOf(
        DocchiRepository(),
        BajeczkiRepository(),
        ObejrzyjtoRepository(accounts),
        FilmanRepository(accounts),
        EkinoRepository(accounts),
        CustomSourceRepository(customSources),
    ),
) {
    private val providersById = providers.associateBy { it.providerId }

    suspend fun loadHome(): List<MediaItem> = loadFromProviders { it.loadHome() }

    suspend fun search(query: String): List<MediaItem> {
        if (query.isBlank()) return emptyList()
        return loadFromProviders { it.search(query) }
    }

    suspend fun loadDetails(item: MediaItem): MediaDetails = coroutineScope {
        val sourceEntries = item.sources()
        val results = sourceEntries.map { source ->
            async {
                val provider = providersById[source.providerId]
                    ?: throw IllegalStateException("Nieobsługiwane źródło: ${source.provider}")
                captureProviderResult { provider.loadDetails(source) }
            }
        }.map { it.await() }
        val details = results.mapNotNull { it.getOrNull() }
        if (details.isEmpty()) {
            val cause = results.firstNotNullOfOrNull { it.exceptionOrNull() }
            throw IllegalStateException(
                cause?.message ?: "Nie udało się pobrać szczegółów tytułu.",
                cause,
            )
        }
        MediaDetails(item, details)
    }

    suspend fun loadEpisodeLinks(providerDetails: ProviderDetails, episode: MediaEpisode): List<StreamLink> {
        val provider = providersById[providerDetails.source.providerId]
            ?: throw IllegalStateException("Nieobsługiwane źródło: ${providerDetails.source.provider}")
        return provider.loadEpisodeLinks(providerDetails.source, episode)
    }

    private suspend fun loadFromProviders(
        block: suspend (NativeCatalogSource) -> List<MediaItem>,
    ): List<MediaItem> = coroutineScope {
        val results = providers.map { provider ->
            async { captureProviderResult { block(provider) } }
        }.map { it.await() }
        val items = results.flatMap { it.getOrNull().orEmpty() }.distinctBy { it.id }
        if (items.isNotEmpty()) return@coroutineScope groupMatchingTitles(items)

        val cause = results.firstNotNullOfOrNull { it.exceptionOrNull() }
        throw IllegalStateException(
            cause?.message ?: "Nie udało się pobrać katalogu z żadnego źródła.",
            cause,
        )
    }

    private suspend fun <T> captureProviderResult(block: suspend () -> T): Result<T> = try {
        Result.success(block())
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (error: Throwable) {
        Result.failure(error)
    }

    private fun groupMatchingTitles(items: List<MediaItem>): List<MediaItem> {
        val groups = linkedMapOf<String, MutableList<MediaItem>>()
        items.forEach { item ->
            val normalized = normalize(item.title)
            val key = if (normalized.isBlank()) item.id else "$normalized|${item.isSeries}"
            groups.getOrPut(key) { mutableListOf() }.add(item)
        }
        return groups.map { (key, group) ->
            val ranked = group.distinctBy { it.providerId to it.detailUrl }
                .sortedWith(compareBy<MediaItem>({ providerPriority(it.providerId) }, { it.title.length }))
            val primary = ranked.first()
            val refs = ranked.map { item ->
                MediaSourceRef(
                    id = item.id,
                    providerId = item.providerId,
                    provider = item.provider,
                    detailUrl = item.detailUrl,
                    posterUrl = item.posterUrl,
                    category = item.category,
                    isSeries = item.isSeries,
                    year = item.year,
                    title = item.title,
                )
            }
            if (refs.size == 1) primary.copy(sourceEntries = refs)
            else primary.copy(
                id = "group:${stableHash(key)}",
                provider = refs.joinToString(" · ") { it.provider }.distinctLabels(),
                sourceEntries = refs,
            )
        }.sortedWith(compareByDescending<MediaItem> { it.sourceEntries.size }.thenBy { it.title.lowercase(Locale.ROOT) })
    }

    private fun providerPriority(id: String): Int = when (id) {
        "obejrzyjto" -> 0
        "ekino" -> 1
        "filman" -> 2
        "docchi" -> 3
        "bajeczki" -> 4
        else -> 5
    }

    private fun String.distinctLabels(): String = split(" · ").distinct().joinToString(" · ")

    private fun stableHash(value: String): String = MessageDigest.getInstance("SHA-256")
        .digest(value.toByteArray(Charsets.UTF_8))
        .take(12)
        .joinToString("") { "%02x".format(it) }

    private fun normalize(value: String): String = Normalizer
        .normalize(value.lowercase(Locale.ROOT), Normalizer.Form.NFD)
        .replace(Regex("\\p{Mn}+"), "")
        .replace(Regex("[^\\p{L}\\p{N}\\s]"), " ")
        .replace(Regex("\\s+"), " ")
        .trim()
}
