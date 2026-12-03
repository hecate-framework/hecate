-- The domain: authors, books and covers, kept in memory. It knows nothing
-- about HTTP; it reports a broken rule by raising a problem, which the
-- framework answers.
local hecate = require("hecate")
local problems = require("bookshelf.problems")

local catalogue = {}

---@class traffic.NewBook
---@field title string
---@field isbn string
---@field author_id integer
---@field year? integer

---@class traffic.Cover
---@field book_id integer
---@field file string  the name the application chose, never the client's
---@field original_name? string  the name the client sent, kept as data
---@field media_type string
---@field size integer
---@field alt? string
---@field bytes string

---@class traffic.Store
---@field authors table[]  by id
---@field books table[]  by id
---@field isbns table<string, true>  the ISBNs on the shelf
---@field covers table<integer, traffic.Cover>  by book id

--- A new, empty catalogue.
---@return traffic.Store
function catalogue.new()
  return { authors = {}, books = {}, isbns = {}, covers = {} }
end

--- Adds an author.
---@param shelf traffic.Store
---@param name string
---@return table author
function catalogue.add_author(shelf, name)
  local author = { id = #shelf.authors + 1, name = name }
  shelf.authors[author.id] = author
  return author
end

--- Finds an author, or returns the 404 problem.
---@param shelf traffic.Store
---@param id integer
---@return table|hecate.kernel.problem.ProblemDetails
function catalogue.find_author(shelf, id)
  return shelf.authors[id]
    or hecate.problem.NotFound({ detail = "No author has this id.", extensions = { id = id } })
end

--- Adds a book. Raises `UnknownAuthor` or `DuplicateIsbn`.
---@param shelf traffic.Store
---@param new traffic.NewBook
---@return table book
function catalogue.add_book(shelf, new)
  if not shelf.authors[new.author_id] then
    error(problems.UnknownAuthor({
      detail = "No author has this id.",
      extensions = { author_id = new.author_id },
    }))
  end
  if shelf.isbns[new.isbn] then
    error(problems.DuplicateIsbn({
      detail = "A book with this ISBN is already on the shelf.",
      extensions = { isbn = new.isbn },
    }))
  end
  local book = {
    id = #shelf.books + 1,
    title = new.title,
    isbn = new.isbn,
    author_id = new.author_id,
    year = new.year,
  }
  shelf.books[book.id] = book
  shelf.isbns[book.isbn] = true
  return book
end

--- Finds a book, or returns the 404 problem.
---@param shelf traffic.Store
---@param id integer
---@return table|hecate.kernel.problem.ProblemDetails
function catalogue.find_book(shelf, id)
  return shelf.books[id]
    or hecate.problem.NotFound({ detail = "No book has this id.", extensions = { id = id } })
end

--- The books that match a filter, in the order they were added.
---@param shelf traffic.Store
---@param filter { author_id?: integer, from_year?: integer, limit: integer }
---@return table[]
function catalogue.list_books(shelf, filter)
  local list = {}
  for _, book in ipairs(shelf.books) do
    local wanted = (filter.author_id == nil or book.author_id == filter.author_id)
      and (filter.from_year == nil or (book.year ~= nil and book.year >= filter.from_year))
    if wanted then
      list[#list + 1] = book
      if #list == filter.limit then break end
    end
  end
  return list
end

--- Keeps the cover of a book, replacing the previous one.
---@param shelf traffic.Store
---@param cover traffic.Cover
function catalogue.set_cover(shelf, cover)
  shelf.covers[cover.book_id] = cover
end

return catalogue
