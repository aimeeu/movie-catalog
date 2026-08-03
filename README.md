# Udacity Full Stack Web Developer - Project 4 - Item Catalog

I developed this project using Python 3.6, Pipenv, and Pycharm 2018.2.4 on Ubuntu 18.04 LTS.
It has since been updated to run on Python 3.14 with current dependency versions.

I based this project on the Movie Trailer project, which was the first project in this nanodegree.


### Example Run Configuration From PyCharm

![PyCharm configuration](docs/pycharm.png)

## Installation

### Prerequisites

- Python 3.14
- [pipenv](https://pipenv.readthedocs.io/)

### Install and Run

![Install and run diagram](docs/install-and-run.png)

1. Clone the repo using anonymous HTTPS

   ```bash
   git clone https://github.com/aimeeu/udacity_fsnd_proj4_item_catalog.git
   ```

2. `cd` to the u* directory to create a virtual environment and install the
   application's dependencies

   ```bash
   cd u*
   pipenv install
   ```

3. Create and load the database; a default user ("admin") is created with no
   OAuth data; the admin user is the User who is associated with the supplied
   Category and Movie records

   ```bash
   pipenv run python application.py --setup
   ```

   Records created:

   ![Database records](docs/database-records.png)

4. Update the client_secret.json file with the Client ID and Client Secret values from Github

   ![Github secrets](docs/github-secrets.png)

5. Because this is a dev environment **without** certificates and Github expects
   HTTPS, export the Flask-Dance OAUTHLIB_INSECURE_TRANSPORT=1 environment variable
   to enable running without HTTPS

   ```bash
   export OAUTHLIB_INSECURE_TRANSPORT=1
   ```

6. Run the application

   ```bash
   pipenv run python application.py
   ```

Open your browser and access `http://localhost:5000`.

## Test Required Functionality

> Note: The images contain records I created while testing

### Unauthenticated Users

Unauthenticated users may access the Home and View Details pages.

![Home page not logged in](docs/home-notLoggedIn.png)

1. Click **Github Log In** to authenticate via GitHub
2. Click **Movies JSON** to view all the movies in JSON format

![Movies JSON](docs/movies-json.png)

#### View Movie Details - User Not Authenticated

![Movie details not logged in](docs/movie-detailsNotLoggedIn.png)

### Authenticated Users

#### Logging In - Github Auth

Clicking **Github Log In** redirects the user to the Github oauth page.

![Github auth](docs/github-auth.png)

Click **authorize** to authenticate via Github. The application then processes
the authentication, creates User and OAuth records if they don't exist, and logs
the user into the app.

#### Home Page View - User Authenticated

![Home page logged in](docs/home-loggedIn.png)

1. Username is displayed
2. Log Out link displayed
3. Categories: all categories are listed; clicking a category link displays the
   movies for that category
4. Selecting **All Categories Recent Movies** loads the 10 most recently modified
   movies on the right; the column header changes to display the selected
   category
5. **Click the movie's title** to view details
6. Click **Edit** to edit the movie's details; **note**: only visible if the
   authenticated user is the person who created the movie record
7. Click **Delete** to edit the movie's details; **note**: only visible if the
   authenticated user is the person who created the movie record
8. Click **Add Movie** to add a new movie; **note**: only visible if the user is authenticated
9. Click **Home** to return to the Home page
10. Click **Movies JSON** to display a JSON list of all movies in the database; opens in a new tab

**View of Action Movies:**

![Home page action movies](docs/home-actionMovies.png)

#### View Movie Details

![Movie view details](docs/movie-viewDetails.png)

1. Click **Trailer** to open a new tab and watch the trailer
2. Click **Edit** to edit details; click **Delete** to delete the movie; both
   **Edit** and **Delete** redirect to new pages; **note**: **Edit** and **Delete**
   are only visible to an authenticated user who is also the creator of the movie
   record
3. Click **JSON** to open a new tab that displays the movie data in JSON format

![Movie JSON](docs/movie-json.png)

#### Edit Movie Details

![Movie edit](docs/movie-edit.png)

All fields are required, as specified by `required="true"` in the form fields. Click the **Submit** button to save changes.

**Security risk**: no fields are sanitized before being added to the database,
which leaves this application open to scripting attacks.

**Field validation**: neither URL field is validated at this time; in future, use RFC3987 and Regex libraries for this

![Movie updated message](docs/movie-updatedMsg.png)

After submitting the form, you return to the Home page, where a success message is displayed.

#### Add Movie

Click **Add Movie** on the top menu bar.

![Movie add](docs/movie-add.png)

All fields are required, as specified by `required="true"` in the form fields. Click the **Submit** button to save changes.

![Movie add message](docs/movie-addMsg.png)

After submitting the form, you return to the Home page, where a success message is displayed.

#### Delete Movie

Select **Delete** from either the Home page or View Movie page.

![Movie delete](docs/movie-delete.png)

Press **Delete** on the confirmation page. You then return to the Home page.

![Movie delete message](docs/movie-deleteMsg.png)
