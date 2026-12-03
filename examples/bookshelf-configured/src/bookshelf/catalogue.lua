-- The domain: authors and books, kept in memory. It knows nothing about
-- HTTP; it reports a broken rule by raising a problem, which the framework
-- answers, and it records what happened with `hecate.log`.
local hecate = require("hecate")
local log = require("hecate.log")
local problems = require("bookshelf.problems")

local catalogue = {}

---@class bookshelf.configured.NewBook
---@field title string
---@field isbn string
---@field author_id integer
---@field year? integer

---@class bookshelf.configured.Store
---@field authors table[]  by id
---@field books table[]  by id
---@field isbns table<string, true>  the ISBNs on the shelf

--- A new, empty catalogue.
---@return bookshelf.configured.Store
function catalogue.new()
  return { authors = {}, books = {}, isbns = {} }
end

--- Adds an author.
---@param shelf bookshelf.configured.Store
---@param name string
---@return table author
function catalogue.add_author(shelf, name)
  local author = { id = #shelf.authors + 1, name = name }
  shelf.authors[author.id] = author
  return author
end

--- Adds a book. Raises `UnknownAuthor` or `DuplicateIsbn`.
---@param shelf bookshelf.configured.Store
---@param new bookshelf.configured.NewBook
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
  -- A record with named fields, not a sentence. The logger is the default
  -- one, which the application installs from its `logging.*` keys at boot.
  log.default():informational("book added", { book_id = book.id, isbn = book.isbn })
  return book
end

--- Finds a book, or returns the 404 problem.
---@param shelf bookshelf.configured.Store
---@param id integer
---@return table|hecate.kernel.problem.ProblemDetails
function catalogue.find_book(shelf, id)
  return shelf.books[id] or hecate.problem.NotFound({ detail = "No book has this id.", extensions = { id = id } })
end

--- The books that match a filter, in the order they were added.
---@param shelf bookshelf.configured.Store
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

return catalogue
