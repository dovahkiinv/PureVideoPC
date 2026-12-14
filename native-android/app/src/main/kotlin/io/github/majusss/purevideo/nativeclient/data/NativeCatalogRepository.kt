package io.github.majusss.purevideo.nativeclient.data

import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope

class NativeCatalogRepository(
    private val docchi: DocchiRepository = DocchiRepository(),
    private val bajeczki: BajeczkiRepository = BajeczkiRepository(),
    private val obejrzyjto: ObejrzyjtoRepository = ObejrzyjtoRepository(),
) {
    suspend fun loadHome(): List<MediaItem> = coroutineScope {
        val docchiResult = async { runCatching { docchi.loadHome() } }
        val bajeczkiResult = async { runCatching { bajeczki.loadHome() } }
        val obejrzyjtoResult = async { runCatching { obejrzyjto.loadHome() } }
        val docchiItems = docchiResult.await()
        val bajeczkiItems = bajeczkiResult.await()
        val obejrzyjtoItems = obejrzyjtoResult.await()

        val items = (
            docchiItems.getOrNull().orEmpty() +
                bajeczkiItems.getOrNull().orEmpty() +
                obejrzyjtoItems.getOrNull().orEmpty()
            ).distinctBy { it.id }
        if (items.isNotEmpty()) return@coroutineScope items

        val cause = docchiItems.exceptionOrNull()
            ?: bajeczkiItems.exceptionOrNull()
            ?: obejrzyjtoItems.exceptionOrNull()
        throw IllegalStateException(
            cause?.message ?: "Nie udało się pobrać katalogu z żadnego źródła.",
            cause,
        )
    }

    suspend fun search(query: String): List<MediaItem> = coroutineScope {
        val docchiResult = async { runCatching { docchi.search(query) } }
        val bajeczkiResult = async { runCatching { bajeczki.search(query) } }
        val obejrzyjtoResult = async { runCatching { obejrzyjto.search(query) } }
        val docchiItems = docchiResult.await()
        val bajeczkiItems = bajeczkiResult.await()
        val obejrzyjtoItems = obejrzyjtoResult.await()
        val items = (
            docchiItems.getOrNull().orEmpty() +
                bajeczkiItems.getOrNull().orEmpty() +
                obejrzyjtoItems.getOrNull().orEmpty()
            ).distinctBy { it.id }
        if (items.isNotEmpty() || docchiItems.isSuccess || bajeczkiItems.isSuccess || obejrzyjtoItems.isSuccess) {
            return@coroutineScope items
        }

        val cause = docchiItems.exceptionOrNull()
            ?: bajeczkiItems.exceptionOrNull()
            ?: obejrzyjtoItems.exceptionOrNull()
        throw IllegalStateException(
            cause?.message ?: "Nie udało się wyszukać tytułów.",
            cause,
        )
    }
}
