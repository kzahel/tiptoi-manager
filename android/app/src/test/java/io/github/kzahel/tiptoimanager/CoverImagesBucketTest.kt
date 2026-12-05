package io.github.kzahel.tiptoimanager

import org.junit.Assert.assertEquals
import org.junit.Test

class CoverImagesBucketTest {
    @Test fun tilesAcrossLibraryAndDetailShareDecodeBuckets() {
        // List thumbnails (44-56dp) share 192; Library grid and Title detail share 512.
        assertEquals(192, coverBucket(115))
        assertEquals(192, coverBucket(147))
        assertEquals(192, coverBucket(192))
        assertEquals(512, coverBucket(347))
        assertEquals(512, coverBucket(482))
        assertEquals(512, coverBucket(512))
        assertEquals(1024, coverBucket(720))
    }

    @Test fun lookupOrderPrefersExactThenLargerThenSmallerPlaceholder() {
        assertEquals(
            listOf(192 to true, 512 to true, 1024 to true),
            coverLookupOrder(192),
        )
        assertEquals(
            listOf(512 to true, 1024 to true, 192 to false),
            coverLookupOrder(512),
        )
        assertEquals(
            listOf(1024 to true, 512 to false, 192 to false),
            coverLookupOrder(1024),
        )
    }
}
