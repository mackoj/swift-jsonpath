extension JSONPath {
    /// A cheat sheet of JSONPath syntax in both Dialects, as Markdown, for an app to show the people who type paths.
    ///
    /// It is the text of `CHEATSHEET.md` at the root of the repository: the basics, Filters and Function extensions
    /// of ``Dialect/rfc9535``, the Jayway operators and Path functions of ``Dialect/jayway``, where the two differ,
    /// and JSON Pointer. Every example query in it comes with what it selects from the sample document it shows, and
    /// the tests run each one, so the sheet stays true to the library.
    ///
    /// It uses headings, tables and fenced code blocks, so render it with a view that supports GitHub-flavoured
    /// Markdown; SwiftUI's `Text` renders inline Markdown only.
    public static let cheatSheet = #"""
        # JSONPath cheat sheet

        A JSONPath query selects values from a JSON document. Queries come in two dialects:

        - **RFC 9535**, the IETF standard: strict, and the default.
        - **Jayway**, the dialect of Jayway JsonPath: `[?(…)]` filters, extra operators and path functions.

        Every example below runs against this document, and the last column is what it selects.

        ```json
        {"store": {"book": [
          {"category": "reference", "author": "Nigel Rees", "title": "Sayings of the Century", "price": 8.95},
          {"category": "fiction", "author": "Herman Melville", "title": "Moby Dick", "isbn": "0-553-21311-3", "price": 8.99},
          {"category": "fiction", "author": "J. R. R. Tolkien", "title": "The Lord of the Rings", "price": 22.99}
        ], "bicycle": {"color": "red", "price": 19.95}}}
        ```

        ## Basics (both dialects)

        | Query | Selects | Result |
        |---|---|---|
        | `$.store.bicycle.color` | `$` is the document; `.name` a member | `["red"]` |
        | `$['store']['bicycle']['price']` | the same in bracket notation | `[19.95]` |
        | `$.store.book[0].title` | an array element, counting from 0 | `["Sayings of the Century"]` |
        | `$.store.book[-1].title` | counting from the end | `["The Lord of the Rings"]` |
        | `$.store.book[0,2].price` | several indices (or names) | `[8.95, 22.99]` |
        | `$.store.book[0:2].title` | a slice `[start:end]`, end excluded | `["Sayings of the Century", "Moby Dick"]` |
        | `$.store.book[*].author` | every element | `["Nigel Rees", "Herman Melville", "J. R. R. Tolkien"]` |
        | `$.store.bicycle.*` | every member | `["red", 19.95]` |
        | `$..price` | `..` searches at every depth | `[8.95, 8.99, 22.99, 19.95]` |
        | `$..book[-1].author` | descendants, then a selector | `["J. R. R. Tolkien"]` |

        ## Filters (RFC 9535)

        `[?…]` keeps the children for which the expression holds; `@` is the child being tested.

        | Query | Selects | Result |
        |---|---|---|
        | `$.store.book[?@.price < 10].title` | a comparison: `==` `!=` `<` `<=` `>` `>=` | `["Sayings of the Century", "Moby Dick"]` |
        | `$.store.book[?@.isbn].title` | elements that have the member | `["Moby Dick"]` |
        | `$.store.book[?!@.isbn].title` | elements that lack it | `["Sayings of the Century", "The Lord of the Rings"]` |
        | `$.store.book[?@.category == 'fiction' && @.price > 10].title` | `&&` and, `!` not, `( )` grouping | `["The Lord of the Rings"]` |
        | `$.store.book[?@.price < $.store.bicycle.price].title` | a comparison with another value of the document | `["Sayings of the Century", "Moby Dick"]` |
        | `$.store[?@.color == 'red']` | on an object, the filter tests its members | `[{"color": "red", "price": 19.95}]` |
        | `$.store.book[0:3:2].title` | a slice with a step `[start:end:step]` | `["Sayings of the Century", "The Lord of the Rings"]` |
        | `$.store.book[::-1].price` | a negative step walks backwards | `[22.99, 8.99, 8.95]` |

        `||` is "or". Strings are in single or double quotes. Comparisons are strict: `'1' == 1` is false.

        ## Functions (RFC 9535)

        | Query | Selects | Result |
        |---|---|---|
        | `$.store.book[?length(@.title) > 21].title` | `length`: characters of a string, size of an array or object | `["Sayings of the Century"]` |
        | `$.store.book[?count(@.isbn) > 0].title` | `count`: number of nodes a query selects | `["Moby Dick"]` |
        | `$.store.book[?match(@.author, '.*Tolkien')].title` | `match`: the whole string matches the regex | `["The Lord of the Rings"]` |
        | `$.store.book[?search(@.title, 'the')].title` | `search`: the regex matches part of the string | `["Sayings of the Century", "The Lord of the Rings"]` |

        `value(query)` turns a query that selects one node into its value, to compare it. Regexes are I-Regexp (RFC 9485), a
        portable subset of the usual syntax.

        ## Filters and operators (Jayway)

        Jayway writes filters as `[?(…)]`, compares loosely, and adds operators.

        | Query | Selects | Result |
        |---|---|---|
        | `$.store.book[?(@.price < 10)].title` | a comparison, in parentheses | `["Sayings of the Century", "Moby Dick"]` |
        | `$.store.book[?(@.isbn)].title` | elements that have the member | `["Moby Dick"]` |
        | `$.store.book[?(@.price == '8.95')].title` | loose `==`: the string equals the number | `["Sayings of the Century"]` |
        | `$.store.book[?(@.price === '8.95')].title` | strict `===` (and `!==`): types must match too | `[]` |
        | `$..book[?(@.author =~ /.*REES/i)].title` | `=~ /regex/flags`, `i` ignores case | `["Sayings of the Century"]` |
        | `$.store.book[?(@.category in ['fiction'])].title` | `in`: the value is in the list | `["Moby Dick", "The Lord of the Rings"]` |
        | `$.store.book[?(@.category nin ['fiction'])].title` | `nin`: the value is not in the list | `["Sayings of the Century"]` |
        | `$.store.book[?(@.title contains 'Lord')].title` | `contains`: a substring, or an element of an array | `["The Lord of the Rings"]` |
        | `$.store.book[?(@.title size 9)].title` | `size`: length of a string or array | `["Moby Dick"]` |
        | `store.bicycle.color` | the leading `$` can be left out | `["red"]` |

        Other operators: `empty true|false`, `subsetof`, `anyof`, `noneof`, `all` (lists), `type` and `exists`.

        ## Path functions (Jayway)

        A path function ends a query and computes one value from what it selects.

        | Query | Selects | Result |
        |---|---|---|
        | `$.store.book.length()` | the number of elements (or members, or characters) | `[3]` |
        | `$.store.book[0].title.length()` | on a string, its length | `[22]` |
        | `$.store.bicycle.keys()` | the member names of an object | `[["color", "price"]]` |

        Also: `size()`, `min()`, `max()`, `avg()`, `sum()`, `stddev()` over numbers; `concat(…)` and `append(…)`; `first()`,
        `last()` and `index(n)` of an array.

        ## Where the dialects differ

        | | RFC 9535 | Jayway |
        |---|---|---|
        | Filter syntax | `[?expr]` | `[?(expr)]` or `[?expr]` |
        | Filter on an object | tests each member | tests the object itself |
        | Comparisons | strict and typed | loose (`'1' == 1`), plus `===` / `!==` |
        | Implicit root (`store.book`) | – | ✓ |
        | Slice step `0` | selects nothing | treated as `1` |
        | Comparison with a missing member | false | the filter fails |

        ## JSON Pointer (RFC 6901)

        A JSON Pointer names exactly one value: `/` separates the steps, `~1` stands for `/` and `~0` for `~` in a name.

        ```text
        /store/book/0/title     "Sayings of the Century"
        /store/bicycle          {"color": "red", "price": 19.95}
        #/store/bicycle/color   the URI fragment form: "red"
        /store/book/-           when setting a value: appends to the array
        ```

        """#
}
