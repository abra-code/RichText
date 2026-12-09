package com.abracode.richtext

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.LinkAnnotation
import com.abracode.richtext.model.RichTextDocument
import com.abracode.richtext.model.RichTextBlock
import com.abracode.richtext.rendering.RichTextColors
import com.abracode.richtext.rendering.buildRichInlines
import org.junit.Assert.assertEquals
import org.junit.Test

// A link is one link however its words are styled, and with links off (a disabled view) it keeps its look but
// is no link.
class RichTextInlineLinksTest {
    private val colors = RichTextColors(
        body = Color.Black, secondary = Color.Gray, link = Color.Blue, codeFill = Color.LightGray,
        separator = Color.Gray, keyword = Color.Magenta, string = Color.Red, number = Color.Cyan, comment = Color.Green,
    )

    private fun inlines(markdown: String) =
        (RichTextDocument.parse(markdown).blocks.single() as RichTextBlock.Paragraph).inlines

    @Test fun aLinkWithAStyledWordIsOneLink() {
        val text = buildRichInlines(inlines("See [the **site**](https://example.com) now."), colors, Color.Black).text
        val links = text.getLinkAnnotations(0, text.length)
        assertEquals(1, links.size)
        assertEquals("https://example.com", (links.single().item as LinkAnnotation.Url).url)
        assertEquals("the site", text.text.substring(links.single().start, links.single().end))
    }

    @Test fun withLinksOffTheTextKeepsTheLinkColorAndIsNoLink() {
        val text = buildRichInlines(inlines("See [the **site**](https://example.com) now."), colors, Color.Black,
                                    linksEnabled = false).text
        assertEquals("See the site now.", text.text)
        assertEquals(0, text.getLinkAnnotations(0, text.length).size)
        val linkColored = text.spanStyles.filter { it.item.color == Color.Blue }.map { text.text.substring(it.start, it.end) }
        assertEquals("the site", linkColored.joinToString(""))
    }
}
