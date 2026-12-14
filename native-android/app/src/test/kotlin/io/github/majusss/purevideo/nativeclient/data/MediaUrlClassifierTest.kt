package io.github.majusss.purevideo.nativeclient.data

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class MediaUrlClassifierTest {
    @Test
    fun recognizesDirectMediaExtensionsWithSignedQueries() {
        assertTrue(MediaUrlClassifier.isDirectMediaUrl("https://cdn.example/video/feature.m3u8?token=abc123"))
        assertTrue(MediaUrlClassifier.isDirectMediaUrl("https://cdn.example/feature.mp4?Expires=123&Signature=xyz"))
        assertTrue(MediaUrlClassifier.isDirectMediaUrl("https://cdn.example/manifest.mpd"))
        assertTrue(MediaUrlClassifier.isDirectMediaUrl("//cdn.example/video.webm?token=ok"))
    }

    @Test
    fun recognizesMediaUrlsWrappedInCommonQueryParameters() {
        assertTrue(MediaUrlClassifier.isDirectMediaUrl("https://redirect.example/play?file=https%3A%2F%2Fcdn.example%2Fmovie.mp4"))
        assertTrue(MediaUrlClassifier.isDirectMediaUrl("https://redirect.example/play?src=https%3A%2F%2Fcdn.example%2Fmovie.m3u8"))
    }

    @Test
    fun doesNotTreatAnEmbedPageOrMediaMentionAsAStream() {
        assertFalse(MediaUrlClassifier.isDirectMediaUrl("https://player.example/embed/feature"))
        assertFalse(MediaUrlClassifier.isDirectMediaUrl("https://player.example/watch?next=movie.mp4"))
        assertFalse(MediaUrlClassifier.isDirectMediaUrl(""))
    }
}
