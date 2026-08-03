I want to refactor the movie-catalog into 3 separate services: frontend, backend, and database. Each service needs to have its own Docker image. I plan to deploy these services with HashiCorp Nomad (https://developer.hashicorp.com/nomad) . I want to use the movie-catalog application to demo these Nomad and Consul features in the Nomad job specification:

1. Nomad native service discovery
2. Consul service discovery 
3. Consul service mesh. consul connect with upstreams
4. Consul service mesh. consul connect with transparent proxy

Each movie-catalog service should have unit tests. 

the movie-catalog should be a well-structured Python project.

I do not need external authentication functionality (ie, I do not need GitHub login functionality). 

The user should be able to access the site, browse the movie catalog, edit a
movie, delete a movie, and add a movie.

What questions do you have?