-- The domain: authors and books, kept in memory. It is a service: the
-- container builds it once and hands it to the controllers that need it. It
-- knows nothing about HTTP; it reports a broken rule by raising a problem,
-- which the framework answers, and it records what happened.
local core = require("hecate.core")
local hecate = require("hecate")
local log = require("hecate.log")
local problems = require("bookshelf.catalogue.problems")

---@class bookshelf.structured.NewBook
---@field title string
---@field isbn string
---@field author_id integer
---@field year? integer

---@class bookshelf.structured.Book
---@field id integer
---@field title string
---@field isbn string
---@field author_id integer
---@field year? integer

---@class bookshelf.structured.Author
---@field id integer
---@field name string

--- The catalogue of the shelf.
---@class bookshelf.structured.Catalogue
---@field _authors bookshelf.structured.Author[]  by id
---@field _books bookshelf.structured.Book[]  by id
---@field _isbns table<string, true>  the ISBNs on the shelf
---@overload fun(): bookshelf.structured.Catalogue
local Catalogue = core.class("Catalogue")

function Catalogue:init()
  self._authors, self._books, self._isbns = {}, {}, {}
end

--- Adds an author.
---@param name string
---@return bookshelf.structured.Author
function Catalogue:add_author(name)
  local author = { id = #self._authors + 1, name = name }
  self._authors[author.id] = author
  return author
end

--- The authors, in the order they were added.
---@return bookshelf.structured.Author[]
function Catalogue:authors()
  return self._authors
end

--- Adds a book. Raises `UnknownAuthor` or `DuplicateIsbn`.
---@param new bookshelf.structured.NewBook
---@return bookshelf.structured.Book
function Catalogue:add_book(new)
  if not self._authors[new.author_id] then
    error(problems.UnknownAuthor({
      detail = "No author has this id.",
      extensions = { author_id = new.author_id },
    }))
  end
  if self._isbns[new.isbn] then
    error(problems.DuplicateIsbn({
      detail = "A book with this ISBN is already on the shelf.",
      extensions = { isbn = new.isbn },
    }))
  end
  local book = {
    id = #self._books + 1,
    title = new.title,
    isbn = new.isbn,
    author_id = new.author_id,
    year = new.year,
  }
  self._books[book.id] = book
  self._isbns[book.isbn] = true
  log.default():informational("book added", { book_id = book.id, isbn = book.isbn })
  return book
end

--- Finds a book, or returns the 404 problem.
---@param id integer
---@return bookshelf.structured.Book|hecate.kernel.problem.ProblemDetails
function Catalogue:find_book(id)
  return self._books[id] or hecate.problem.NotFound({ detail = "No book has this id.", extensions = { id = id } })
end

--- The books that match a filter, in the order they were added.
---@param filter { author_id?: integer, from_year?: integer, limit: integer }
---@return bookshelf.structured.Book[]
function Catalogue:list_books(filter)
  local list = {}
  for _, book in ipairs(self._books) do
    local wanted = (filter.author_id == nil or book.author_id == filter.author_id)
      and (filter.from_year == nil or (book.year ~= nil and book.year >= filter.from_year))
    if wanted then
      list[#list + 1] = book
      if #list == filter.limit then break end
    end
  end
  return list
end

--- The number of books of each author.
---@return table<integer, integer> counts  by author id
function Catalogue:count_books_by_author()
  local counts = {}
  for _, book in ipairs(self._books) do
    counts[book.author_id] = (counts[book.author_id] or 0) + 1
  end
  return counts
end

core.finalise(Catalogue)

return Catalogue
